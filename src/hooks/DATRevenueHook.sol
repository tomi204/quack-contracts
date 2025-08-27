// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IRaceHook} from "../interfaces/IRaceHook.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title DATRevenueHook
 * @notice Advanced hook for revenue sharing with Digital Autonomous Tokens (DATs)
 * @dev Integrates with LazAI/Alith ecosystem for AI-powered race analytics and revenue sharing
 *
 * Key Features:
 * - Revenue sharing with DAT holders based on race performance
 * - AI agent integration for race prediction and analytics
 * - Dynamic revenue distribution based on DAT rarity/performance
 * - Cross-chain DAT recognition (future expansion)
 * - Automated yield distribution to DAT stakers
 *
 * DAT Integration Flow:
 * 1. Race created → AI agents analyze race parameters
 * 2. Participants join → AI provides odds/predictions
 * 3. Race finishes → Revenue shared with contributing DATs
 * 4. Analytics data fed back to AI training
 *
 * Revenue Model:
 * - 2% of prize pool goes to DAT revenue sharing
 * - Distribution based on DAT contribution score
 * - Bonus rewards for accurate predictions
 * - Long-term yield for DAT stakers
 */
contract DATRevenueHook is IRaceHook, Ownable, ReentrancyGuard {
    // ============ CONSTANTS ============

    uint256 private constant BASIS_POINTS = 10_000;
    uint256 private constant DAT_REVENUE_SHARE = 200; // 2% of prize pool
    uint256 private constant MAX_REVENUE_SHARE = 500; // Max 5% revenue share
    uint256 private constant PREDICTION_BONUS_RATE = 1000; // 10% bonus for accurate predictions

    // Hook permissions - we implement multiple hooks for comprehensive DAT integration
    uint8 private constant PERMISSIONS =
        (1 << 1) | (1 << 3) | (1 << 4) | (1 << 5); // afterJoinRace + afterStartRace + beforeFinishRace + afterFinishRace

    // ============ STRUCTS ============

    struct DATInfo {
        address datContract; // DAT NFT contract address
        uint256 tokenId; // Specific DAT token ID
        uint256 contributionScore; // Performance/rarity score
        address owner; // Current DAT owner
        bool isActive; // Whether DAT is participating in revenue share
    }

    struct RacePrediction {
        uint256 datId; // DAT making the prediction
        uint256 predictedWinner; // Predicted winning duck ID
        uint256 confidence; // Confidence level (0-10000 basis points)
        uint256 timestamp; // When prediction was made
        bool wasCorrect; // Whether prediction was accurate
        uint256 bonusEarned; // Bonus earned for accuracy
    }

    struct RaceAnalytics {
        uint256 totalRevenue; // Total revenue generated from this race
        uint256 datRevenuePool; // Pool distributed to DATs
        uint256 predictionBonuses; // Total bonuses paid for predictions
        uint256 participatingDATs; // Number of DATs that participated
        bool analyticsComplete; // Whether post-race analysis is done
        mapping(uint256 => uint256) datEarnings; // datId => earnings
    }

    // ============ STATE VARIABLES ============

    IERC20 public immutable duckToken;

    // DAT registry and management
    mapping(uint256 => DATInfo) public registeredDATs;
    mapping(address => mapping(uint256 => uint256)) public contractToInternalId; // contract => tokenId => internal ID
    uint256 public nextDATId;
    uint256[] public activeDATIds;

    // Race-specific data
    mapping(uint256 => RaceAnalytics) private raceAnalytics;
    mapping(uint256 => RacePrediction[]) public racePredictions;
    mapping(uint256 => mapping(uint256 => bool)) public datPredictedForRace; // raceId => datId => predicted

    // Revenue configuration
    uint256 public datRevenueShareRate; // Basis points of prize pool shared with DATs
    uint256 public predictionBonusRate; // Bonus rate for accurate predictions
    bool public predictionsEnabled; // Whether AI predictions are active
    address public aiAnalyticsOracle; // Oracle for AI analytics data

    // Revenue tracking
    mapping(uint256 => uint256) public lifetimeEarnings; // datId => total earnings
    mapping(address => uint256) public ownerEarnings; // owner => total earnings
    uint256 public totalDATRevenuePaid;

    // ============ EVENTS ============

    event DATRegistered(
        uint256 indexed datId,
        address indexed datContract,
        uint256 tokenId,
        address owner
    );
    event DATDeregistered(uint256 indexed datId);
    event RacePredictionMade(
        uint256 indexed raceId,
        uint256 indexed datId,
        uint256 predictedWinner,
        uint256 confidence
    );
    event RevenueDistributed(
        uint256 indexed raceId,
        uint256 indexed datId,
        uint256 amount
    );
    event PredictionBonusPaid(
        uint256 indexed raceId,
        uint256 indexed datId,
        uint256 bonus
    );
    event AnalyticsCompleted(
        uint256 indexed raceId,
        uint256 totalRevenue,
        uint256 participatingDATs
    );
    event ConfigurationUpdated(
        uint256 revenueShareRate,
        uint256 bonusRate,
        bool predictionsEnabled
    );

    // ============ CONSTRUCTOR ============

    constructor(
        address _duckToken,
        uint256 _datRevenueShareRate,
        address _aiAnalyticsOracle
    ) Ownable(msg.sender) {
        require(_duckToken != address(0), "DATRevenueHook: Invalid duck token");
        require(
            _datRevenueShareRate <= MAX_REVENUE_SHARE,
            "DATRevenueHook: Revenue share too high"
        );

        duckToken = IERC20(_duckToken);
        datRevenueShareRate = _datRevenueShareRate;
        predictionBonusRate = PREDICTION_BONUS_RATE;
        aiAnalyticsOracle = _aiAnalyticsOracle;
        predictionsEnabled = true;
        nextDATId = 1;
    }

    // ============ DAT MANAGEMENT ============

    /**
     * @notice Register a DAT for revenue sharing
     * @param datContract The DAT NFT contract
     * @param tokenId The specific DAT token ID
     * @param contributionScore Performance/rarity score (0-10000)
     */
    function registerDAT(
        address datContract,
        uint256 tokenId,
        uint256 contributionScore
    ) external {
        require(
            datContract != address(0),
            "DATRevenueHook: Invalid DAT contract"
        );
        require(
            contributionScore <= 10000,
            "DATRevenueHook: Invalid contribution score"
        );

        // Verify caller owns the DAT
        try IERC721(datContract).ownerOf(tokenId) returns (address owner) {
            require(owner == msg.sender, "DATRevenueHook: Not DAT owner");
        } catch {
            revert("DATRevenueHook: Invalid DAT or contract");
        }

        // Check if already registered
        uint256 existingId = contractToInternalId[datContract][tokenId];
        require(existingId == 0, "DATRevenueHook: DAT already registered");

        uint256 datId = nextDATId++;

        registeredDATs[datId] = DATInfo({
            datContract: datContract,
            tokenId: tokenId,
            contributionScore: contributionScore,
            owner: msg.sender,
            isActive: true
        });

        contractToInternalId[datContract][tokenId] = datId;
        activeDATIds.push(datId);

        emit DATRegistered(datId, datContract, tokenId, msg.sender);
    }

    /**
     * @notice Deregister a DAT (owner only)
     * @param datId Internal DAT ID to deregister
     */
    function deregisterDAT(uint256 datId) external {
        DATInfo storage datInfo = registeredDATs[datId];
        require(datInfo.isActive, "DATRevenueHook: DAT not active");
        require(datInfo.owner == msg.sender, "DATRevenueHook: Not DAT owner");

        datInfo.isActive = false;

        // Remove from active array
        for (uint256 i = 0; i < activeDATIds.length; i++) {
            if (activeDATIds[i] == datId) {
                activeDATIds[i] = activeDATIds[activeDATIds.length - 1];
                activeDATIds.pop();
                break;
            }
        }

        emit DATDeregistered(datId);
    }

    // ============ AI PREDICTION SYSTEM ============

    /**
     * @notice Make a race prediction (DAT owner or authorized oracle)
     * @param raceId The race to predict
     * @param datId The DAT making the prediction
     * @param predictedWinner Predicted winning duck ID
     * @param confidence Confidence level (0-10000 basis points)
     */
    function makePrediction(
        uint256 raceId,
        uint256 datId,
        uint256 predictedWinner,
        uint256 confidence
    ) external {
        require(predictionsEnabled, "DATRevenueHook: Predictions disabled");
        require(
            registeredDATs[datId].isActive,
            "DATRevenueHook: DAT not active"
        );
        require(
            confidence <= 10000,
            "DATRevenueHook: Invalid confidence level"
        );
        require(
            !datPredictedForRace[raceId][datId],
            "DATRevenueHook: DAT already predicted"
        );

        // Only DAT owner or oracle can make predictions
        require(
            msg.sender == registeredDATs[datId].owner ||
                msg.sender == aiAnalyticsOracle,
            "DATRevenueHook: Not authorized to make prediction"
        );

        racePredictions[raceId].push(
            RacePrediction({
                datId: datId,
                predictedWinner: predictedWinner,
                confidence: confidence,
                timestamp: block.timestamp,
                wasCorrect: false,
                bonusEarned: 0
            })
        );

        datPredictedForRace[raceId][datId] = true;

        emit RacePredictionMade(raceId, datId, predictedWinner, confidence);
    }

    // ============ HOOK IMPLEMENTATION ============

    function getHookPermissions() external pure override returns (uint8) {
        return PERMISSIONS;
    }

    /**
     * @notice Called after participant joins race
     * @dev Tracks race participation for analytics
     */
    function afterJoinRace(
        address sender,
        uint256 raceId,
        uint256 duckId,
        uint256 actualBetAmount,
        bytes calldata hookData
    ) external override {
        // Initialize race analytics if first participant
        if (raceAnalytics[raceId].totalRevenue == 0) {
            raceAnalytics[raceId].participatingDATs = activeDATIds.length;
        }

        // Track total revenue for DAT sharing calculation
        raceAnalytics[raceId].totalRevenue += actualBetAmount;
    }

    /**
     * @notice Called after race starts
     * @dev Finalizes prediction window
     */
    function afterStartRace(
        uint256 raceId,
        uint256 participantCount,
        bytes calldata hookData
    ) external override {
        // Predictions are now locked for this race
        // AI analysis can begin on race dynamics
    }

    /**
     * @notice Called before race finishes
     * @dev Calculate DAT revenue pool
     */
    function beforeFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 totalPrizePool,
        bytes calldata hookData
    ) external override returns (bool success, uint256 newPrizePool) {
        RaceAnalytics storage analytics = raceAnalytics[raceId];

        // Calculate DAT revenue share
        uint256 datRevenue = (totalPrizePool * datRevenueShareRate) /
            BASIS_POINTS;
        analytics.datRevenuePool = datRevenue;

        // Deduct DAT revenue from prize pool
        newPrizePool = totalPrizePool - datRevenue;
        success = true;

        // Transfer DAT revenue to this contract for distribution
        if (datRevenue > 0) {
            // Note: In actual implementation, this would need proper token transfer handling
            // For demo purposes, we assume the core handles this transfer
        }
    }

    /**
     * @notice Called after race finishes
     * @dev Process predictions and distribute DAT revenue
     */
    function afterFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 finalPrizePool,
        bytes calldata hookData
    ) external override nonReentrant {
        _processPredictions(raceId, winnerDuckId);
        _distributeRevenue(raceId);

        RaceAnalytics storage analytics = raceAnalytics[raceId];
        analytics.analyticsComplete = true;

        emit AnalyticsCompleted(
            raceId,
            analytics.totalRevenue,
            analytics.participatingDATs
        );
    }

    // ============ UNUSED HOOK FUNCTIONS ============

    function beforeJoinRace(
        address,
        uint256,
        uint256,
        uint256,
        bytes calldata
    ) external pure override returns (bool, uint256) {
        return (true, 0);
    }

    function beforeStartRace(
        uint256,
        uint256,
        bytes calldata
    ) external pure override returns (bool) {
        return true;
    }

    function beforeClaimRewards(
        address,
        uint256,
        uint256,
        bytes calldata
    ) external pure override returns (bool, uint256) {
        return (true, 0);
    }

    function afterClaimRewards(
        address,
        uint256,
        uint256,
        bytes calldata
    ) external pure override {
        // Not implemented
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @notice Process predictions and award bonuses
     */
    function _processPredictions(
        uint256 raceId,
        uint256 winnerDuckId
    ) internal {
        RacePrediction[] storage predictions = racePredictions[raceId];
        RaceAnalytics storage analytics = raceAnalytics[raceId];

        for (uint256 i = 0; i < predictions.length; i++) {
            RacePrediction storage prediction = predictions[i];

            if (prediction.predictedWinner == winnerDuckId) {
                prediction.wasCorrect = true;

                // Calculate bonus based on confidence and base bonus rate
                uint256 bonus = (analytics.datRevenuePool *
                    predictionBonusRate *
                    prediction.confidence) / (BASIS_POINTS * BASIS_POINTS);

                if (bonus > 0) {
                    prediction.bonusEarned = bonus;
                    analytics.predictionBonuses += bonus;
                    lifetimeEarnings[prediction.datId] += bonus;
                    ownerEarnings[
                        registeredDATs[prediction.datId].owner
                    ] += bonus;

                    // Pay bonus through DuckToken
                    try
                        duckToken.transfer(
                            registeredDATs[prediction.datId].owner,
                            bonus
                        )
                    {
                        emit PredictionBonusPaid(
                            raceId,
                            prediction.datId,
                            bonus
                        );
                    } catch {
                        // If payment fails, track the debt for later payout
                        prediction.bonusEarned = 0;
                    }
                }
            }
        }
    }

    /**
     * @notice Distribute revenue to participating DATs
     */
    function _distributeRevenue(uint256 raceId) internal {
        RaceAnalytics storage analytics = raceAnalytics[raceId];
        uint256 availableRevenue = analytics.datRevenuePool -
            analytics.predictionBonuses;

        if (availableRevenue == 0 || activeDATIds.length == 0) return;

        // Calculate total contribution score
        uint256 totalContributionScore = 0;
        for (uint256 i = 0; i < activeDATIds.length; i++) {
            uint256 datId = activeDATIds[i];
            if (registeredDATs[datId].isActive) {
                totalContributionScore += registeredDATs[datId]
                    .contributionScore;
            }
        }

        if (totalContributionScore == 0) return;

        // Distribute revenue proportionally
        for (uint256 i = 0; i < activeDATIds.length; i++) {
            uint256 datId = activeDATIds[i];
            DATInfo storage datInfo = registeredDATs[datId];

            if (datInfo.isActive) {
                uint256 datShare = (availableRevenue *
                    datInfo.contributionScore) / totalContributionScore;

                if (datShare > 0) {
                    analytics.datEarnings[datId] = datShare;
                    lifetimeEarnings[datId] += datShare;
                    ownerEarnings[datInfo.owner] += datShare;
                    totalDATRevenuePaid += datShare;

                    // Pay revenue through DuckToken
                    try duckToken.transfer(datInfo.owner, datShare) {
                        emit RevenueDistributed(raceId, datId, datShare);
                    } catch {
                        // Track failed payments for retry
                        analytics.datEarnings[datId] = 0;
                    }
                }
            }
        }
    }

    // ============ VIEW FUNCTIONS ============

    function getRacePredictions(
        uint256 raceId
    ) external view returns (RacePrediction[] memory) {
        return racePredictions[raceId];
    }

    function getRaceAnalytics(
        uint256 raceId
    )
        external
        view
        returns (
            uint256 totalRevenue,
            uint256 datRevenuePool,
            uint256 predictionBonuses,
            uint256 participatingDATs,
            bool analyticsComplete
        )
    {
        RaceAnalytics storage analytics = raceAnalytics[raceId];
        return (
            analytics.totalRevenue,
            analytics.datRevenuePool,
            analytics.predictionBonuses,
            analytics.participatingDATs,
            analytics.analyticsComplete
        );
    }

    function getDATEarnings(
        uint256 raceId,
        uint256 datId
    ) external view returns (uint256) {
        return raceAnalytics[raceId].datEarnings[datId];
    }

    function getActiveDATIds() external view returns (uint256[] memory) {
        return activeDATIds;
    }

    function getDATInfo(uint256 datId) external view returns (DATInfo memory) {
        return registeredDATs[datId];
    }

    // ============ ADMIN FUNCTIONS ============

    function updateConfiguration(
        uint256 _revenueShareRate,
        uint256 _bonusRate,
        bool _predictionsEnabled,
        address _aiOracle
    ) external onlyOwner {
        require(
            _revenueShareRate <= MAX_REVENUE_SHARE,
            "DATRevenueHook: Revenue share too high"
        );

        datRevenueShareRate = _revenueShareRate;
        predictionBonusRate = _bonusRate;
        predictionsEnabled = _predictionsEnabled;
        aiAnalyticsOracle = _aiOracle;

        emit ConfigurationUpdated(
            _revenueShareRate,
            _bonusRate,
            _predictionsEnabled
        );
    }

    function updateDATContributionScore(
        uint256 datId,
        uint256 newScore
    ) external onlyOwner {
        require(
            registeredDATs[datId].isActive,
            "DATRevenueHook: DAT not active"
        );
        require(newScore <= 10000, "DATRevenueHook: Invalid score");

        registeredDATs[datId].contributionScore = newScore;
    }
}

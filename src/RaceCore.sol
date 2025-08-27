// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import {IRaceCore} from "./interfaces/IRaceCore.sol";
import {IRaceHook} from "./interfaces/IRaceHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {QuackToken} from "./QuackToken.sol";

/**
 * @title RaceCore
 * @notice Core contract for QuackDerby race system - inspired by Uniswap v4 architecture
 * @dev Small core with modular hook system for extensible business logic
 *
 * Token Architecture:
 * - DUCK: DuckChain native token, used for entry fees and betting (prize pool)
 * - QUACK: Our governance/rewards token, minted as rewards for winners/referrals
 *
 * Architecture Philosophy:
 * - Core is minimal and focused on state management
 * - Business logic lives in external hook contracts
 * - Hooks can modify behavior at key points in race lifecycle
 * - Gas-efficient through careful state management
 *
 * Race Lifecycle:
 * 1. Created (via Factory) → joinRace() → startRace() → finishRace() → claimRewards()
 * 2. Hooks called before/after each major state change
 * 3. DUCK prize distribution + QUACK rewards minted
 */
contract RaceCore is IRaceCore, ReentrancyGuard, Ownable, Pausable {
    // ============ CONSTANTS ============

    uint256 private constant HOOK_BEFORE_JOIN_RACE = 1 << 0;
    uint256 private constant HOOK_AFTER_JOIN_RACE = 1 << 1;
    uint256 private constant HOOK_BEFORE_START_RACE = 1 << 2;
    uint256 private constant HOOK_AFTER_START_RACE = 1 << 3;
    uint256 private constant HOOK_BEFORE_FINISH_RACE = 1 << 4;
    uint256 private constant HOOK_AFTER_FINISH_RACE = 1 << 5;
    uint256 private constant HOOK_BEFORE_CLAIM_REWARDS = 1 << 6;
    uint256 private constant HOOK_AFTER_CLAIM_REWARDS = 1 << 7;

    // ============ STATE VARIABLES ============

    IERC20 public immutable duckToken; // DuckChain native token (for betting)
    QuackToken public immutable quackToken; // Our governance/rewards token
    address public factory;

    // Race storage
    mapping(uint256 => RaceParams) public races;
    mapping(uint256 => Participant[]) public raceParticipants;
    mapping(uint256 => RaceResult) public raceResults;
    mapping(uint256 => mapping(address => uint256)) public participantIndex; // raceId => participant => index
    mapping(uint256 => uint256) public racePrizePools;
    mapping(uint256 => mapping(address => uint256)) public participantRewards;

    // Global settings
    uint256 public raceCounter;
    uint256 public defaultWinnerShare = 6000; // 60% to winner (DUCK)
    uint256 public defaultSecondShare = 2500; // 25% to second (DUCK)
    uint256 public defaultThirdShare = 1000; // 10% to third (DUCK)
    uint256 public platformFee = 500; // 5% platform fee

    // QUACK reward settings
    uint256 public winnerQuackReward = 100 * 1e18; // 100 QUACK for winner
    uint256 public participantQuackReward = 10 * 1e18; // 10 QUACK for participating

    // ============ ADDITIONAL EVENTS ============

    event QuackRewardMinted(
        uint256 indexed raceId,
        address indexed player,
        uint256 amount
    );

    // ============ MODIFIERS ============

    modifier onlyFactory() {
        require(
            msg.sender == factory || msg.sender == owner(),
            "RaceCore: Only factory/owner can call"
        );
        _;
    }

    modifier raceExists(uint256 raceId) {
        require(races[raceId].raceId != 0, "RaceCore: Race does not exist");
        _;
    }

    modifier raceActive(uint256 raceId) {
        require(races[raceId].isActive, "RaceCore: Race is not active");
        _;
    }

    modifier raceNotStarted(uint256 raceId) {
        require(
            block.timestamp < races[raceId].startTime,
            "RaceCore: Race already started"
        );
        _;
    }

    modifier raceStarted(uint256 raceId) {
        require(
            block.timestamp >= races[raceId].startTime,
            "RaceCore: Race not started yet"
        );
        _;
    }

    // ============ CONSTRUCTOR ============

    constructor(
        address _duckToken,
        address _quackToken,
        address _factory
    ) Ownable(_factory) {
        require(_duckToken != address(0), "RaceCore: Invalid duck token");
        require(_quackToken != address(0), "RaceCore: Invalid quack token");
        require(_factory != address(0), "RaceCore: Invalid factory");

        duckToken = IERC20(_duckToken);
        quackToken = QuackToken(_quackToken);
        factory = _factory;
        _transferOwnership(_factory); // Factory owns the core initially
    }

    // ============ FACTORY FUNCTIONS ============

    /**
     * @notice Create a new race (called by factory)
     * @dev Only factory can create races to ensure proper initialization
     */
    function createRace(
        RaceParams calldata params
    ) external onlyFactory returns (uint256 raceId) {
        raceId = ++raceCounter;

        races[raceId] = RaceParams({
            raceId: raceId,
            entryFee: params.entryFee,
            startTime: params.startTime,
            duration: params.duration,
            maxParticipants: params.maxParticipants,
            hookContract: params.hookContract,
            isActive: true,
            hookData: params.hookData
        });

        emit RaceCreated(
            raceId,
            params.entryFee,
            params.startTime,
            params.hookContract
        );
    }

    // ============ CORE RACE FUNCTIONS ============

    /**
     * @notice Join a race with entry fee + additional bet
     * @param raceId The race to join
     * @param duckId The duck NFT/ID participating (for future NFT integration)
     * @param betAmount Additional bet on top of entry fee
     */
    function joinRace(
        uint256 raceId,
        uint256 duckId,
        uint256 betAmount
    )
        external
        override
        nonReentrant
        whenNotPaused
        raceExists(raceId)
        raceActive(raceId)
        raceNotStarted(raceId)
    {
        RaceParams memory race = races[raceId];
        require(
            raceParticipants[raceId].length < race.maxParticipants,
            "RaceCore: Race is full"
        );
        require(
            participantIndex[raceId][msg.sender] == 0,
            "RaceCore: Already joined race"
        );

        uint256 totalBet = race.entryFee + betAmount;
        uint256 finalBetAmount = totalBet;

        // Call beforeJoinRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_BEFORE_JOIN_RACE)
        ) {
            (bool success, uint256 newBetAmount) = IRaceHook(race.hookContract)
                .beforeJoinRace(
                    msg.sender,
                    raceId,
                    duckId,
                    totalBet,
                    race.hookData
                );
            require(success, "RaceCore: Hook rejected join");
            finalBetAmount = newBetAmount;
        }

        // Transfer tokens to contract (entry fee + bet)
        require(
            duckToken.transferFrom(msg.sender, address(this), finalBetAmount),
            "RaceCore: Transfer failed"
        );

        // Add participant
        raceParticipants[raceId].push(
            Participant({
                player: msg.sender,
                duckId: duckId,
                betAmount: finalBetAmount,
                position: 0, // Will be set when race finishes
                hasClaimed: false
            })
        );

        // Update mappings
        participantIndex[raceId][msg.sender] = raceParticipants[raceId].length; // 1-indexed
        racePrizePools[raceId] += finalBetAmount;

        emit ParticipantJoined(raceId, msg.sender, duckId, finalBetAmount);

        // Call afterJoinRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_AFTER_JOIN_RACE)
        ) {
            IRaceHook(race.hookContract).afterJoinRace(
                msg.sender,
                raceId,
                duckId,
                finalBetAmount,
                race.hookData
            );
        }
    }

    /**
     * @notice Start a race (can be called by anyone after startTime)
     * @param raceId The race to start
     */
    function startRace(
        uint256 raceId
    )
        external
        override
        nonReentrant
        raceExists(raceId)
        raceActive(raceId)
        raceStarted(raceId)
    {
        RaceParams memory race = races[raceId];
        uint256 participantCount = raceParticipants[raceId].length;
        require(
            participantCount >= 2,
            "RaceCore: Need at least 2 participants"
        );

        // Call beforeStartRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_BEFORE_START_RACE)
        ) {
            bool success = IRaceHook(race.hookContract).beforeStartRace(
                raceId,
                participantCount,
                race.hookData
            );
            require(success, "RaceCore: Hook rejected race start");
        }

        emit RaceStarted(raceId, participantCount);

        // Call afterStartRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_AFTER_START_RACE)
        ) {
            IRaceHook(race.hookContract).afterStartRace(
                raceId,
                participantCount,
                race.hookData
            );
        }
    }

    /**
     * @notice Finish a race and set final positions
     * @param raceId The race to finish
     * @param winnerDuckId The duck that won
     * @param finalPositions Array of duck IDs ordered by finish position
     * @dev In production, this would be called by oracle or automated system
     */
    function finishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256[] calldata finalPositions
    ) external override nonReentrant raceExists(raceId) raceActive(raceId) {
        require(
            block.timestamp >= races[raceId].startTime + races[raceId].duration,
            "RaceCore: Race still ongoing"
        );
        require(
            finalPositions.length == raceParticipants[raceId].length,
            "RaceCore: Invalid positions array"
        );

        RaceParams memory race = races[raceId];
        uint256 prizePool = racePrizePools[raceId];
        uint256 finalPrizePool = prizePool;

        // Call beforeFinishRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_BEFORE_FINISH_RACE)
        ) {
            (bool success, uint256 newPrizePool) = IRaceHook(race.hookContract)
                .beforeFinishRace(
                    raceId,
                    winnerDuckId,
                    prizePool,
                    race.hookData
                );
            require(success, "RaceCore: Hook rejected race finish");
            finalPrizePool = newPrizePool;
        }

        // Find winner participant
        address winner;
        for (uint256 i = 0; i < raceParticipants[raceId].length; i++) {
            if (raceParticipants[raceId][i].duckId == winnerDuckId) {
                winner = raceParticipants[raceId][i].player;
                break;
            }
        }
        require(winner != address(0), "RaceCore: Winner not found");

        // Set positions and calculate rewards
        _setFinalPositions(raceId, finalPositions);
        _calculateRewards(raceId, finalPrizePool);

        // Create race result
        raceResults[raceId] = RaceResult({
            raceId: raceId,
            winnerDuckId: winnerDuckId,
            totalPrizePool: finalPrizePool,
            timestamp: block.timestamp,
            winner: winner,
            finalPositions: finalPositions
        });

        // Mark race as inactive
        races[raceId].isActive = false;

        emit RaceFinished(raceId, winnerDuckId, winner, finalPrizePool);

        // Call afterFinishRace hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_AFTER_FINISH_RACE)
        ) {
            IRaceHook(race.hookContract).afterFinishRace(
                raceId,
                winnerDuckId,
                finalPrizePool,
                race.hookData
            );
        }
    }

    /**
     * @notice Claim rewards after race completion
     * @param raceId The completed race to claim from
     */
    function claimRewards(
        uint256 raceId
    ) external override nonReentrant raceExists(raceId) {
        require(!races[raceId].isActive, "RaceCore: Race still active");
        require(
            participantIndex[raceId][msg.sender] != 0,
            "RaceCore: Not a participant"
        );

        uint256 participantIdx = participantIndex[raceId][msg.sender] - 1;
        require(
            !raceParticipants[raceId][participantIdx].hasClaimed,
            "RaceCore: Already claimed"
        );

        uint256 rewardAmount = participantRewards[raceId][msg.sender];
        require(rewardAmount > 0, "RaceCore: No rewards to claim");

        RaceParams memory race = races[raceId];
        uint256 finalRewardAmount = rewardAmount;

        // Call beforeClaimRewards hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_BEFORE_CLAIM_REWARDS)
        ) {
            (bool success, uint256 newRewardAmount) = IRaceHook(
                race.hookContract
            ).beforeClaimRewards(
                    msg.sender,
                    raceId,
                    rewardAmount,
                    race.hookData
                );
            require(success, "RaceCore: Hook rejected claim");
            finalRewardAmount = newRewardAmount;
        }

        // Mark as claimed
        raceParticipants[raceId][participantIdx].hasClaimed = true;
        participantRewards[raceId][msg.sender] = 0;

        // Transfer DUCK prize pool rewards
        if (finalRewardAmount > 0) {
            require(
                duckToken.transfer(msg.sender, finalRewardAmount),
                "RaceCore: DUCK transfer failed"
            );
        }

        // Mint QUACK rewards based on position
        uint256 quackReward = _calculateQuackReward(raceId, participantIdx);
        if (quackReward > 0) {
            try
                quackToken.mintRewards(
                    msg.sender,
                    quackReward,
                    "Race Performance Reward"
                )
            {
                emit QuackRewardMinted(raceId, msg.sender, quackReward);
            } catch {
                // Continue even if QUACK minting fails
            }
        }

        emit RewardsClaimed(raceId, msg.sender, finalRewardAmount);

        // Call afterClaimRewards hook if implemented
        if (
            race.hookContract != address(0) &&
            _hasHookPermission(race.hookContract, HOOK_AFTER_CLAIM_REWARDS)
        ) {
            IRaceHook(race.hookContract).afterClaimRewards(
                msg.sender,
                raceId,
                finalRewardAmount,
                race.hookData
            );
        }
    }

    // ============ VIEW FUNCTIONS ============

    function getRaceParams(
        uint256 raceId
    ) external view override returns (RaceParams memory) {
        return races[raceId];
    }

    function getRaceParticipants(
        uint256 raceId
    ) external view override returns (Participant[] memory) {
        return raceParticipants[raceId];
    }

    function getRaceResult(
        uint256 raceId
    ) external view override returns (RaceResult memory) {
        return raceResults[raceId];
    }

    function getParticipantReward(
        uint256 raceId,
        address participant
    ) external view override returns (uint256) {
        return participantRewards[raceId][participant];
    }

    function isRaceActive(
        uint256 raceId
    ) external view override returns (bool) {
        return races[raceId].isActive;
    }

    function getRacePrizePool(uint256 raceId) external view returns (uint256) {
        return racePrizePools[raceId];
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @notice Set final positions for all participants
     */
    function _setFinalPositions(
        uint256 raceId,
        uint256[] calldata finalPositions
    ) internal {
        for (uint256 i = 0; i < finalPositions.length; i++) {
            for (uint256 j = 0; j < raceParticipants[raceId].length; j++) {
                if (raceParticipants[raceId][j].duckId == finalPositions[i]) {
                    raceParticipants[raceId][j].position = i + 1; // 1-indexed position
                    break;
                }
            }
        }
    }

    /**
     * @notice Calculate reward distribution based on positions
     */
    function _calculateRewards(uint256 raceId, uint256 prizePool) internal {
        uint256 participantCount = raceParticipants[raceId].length;

        // Deduct platform fee first
        uint256 platformFeeAmount = (prizePool * platformFee) / 10000;
        uint256 remainingPool = prizePool - platformFeeAmount;

        // Simple distribution: 60% winner, 25% second, 15% third, rest split equally
        if (participantCount >= 1) {
            uint256 winnerReward = (remainingPool * defaultWinnerShare) / 10000;
            _setParticipantReward(raceId, 1, winnerReward);
            remainingPool -= winnerReward;
        }

        if (participantCount >= 2) {
            uint256 secondReward = (remainingPool * defaultSecondShare) / 8500; // Adjusted for remaining pool
            _setParticipantReward(raceId, 2, secondReward);
            remainingPool -= secondReward;
        }

        if (participantCount >= 3) {
            uint256 thirdReward = (remainingPool * defaultThirdShare) / 6500; // Adjusted for remaining pool
            _setParticipantReward(raceId, 3, thirdReward);
            remainingPool -= thirdReward;
        }

        // Split remaining among all participants (consolation prizes)
        if (remainingPool > 0 && participantCount > 3) {
            uint256 consolationPerParticipant = remainingPool /
                participantCount;
            for (uint256 i = 4; i <= participantCount; i++) {
                _setParticipantReward(raceId, i, consolationPerParticipant);
            }
        }
    }

    /**
     * @notice Set reward for participant at specific position
     */
    function _setParticipantReward(
        uint256 raceId,
        uint256 position,
        uint256 reward
    ) internal {
        for (uint256 i = 0; i < raceParticipants[raceId].length; i++) {
            if (raceParticipants[raceId][i].position == position) {
                participantRewards[raceId][
                    raceParticipants[raceId][i].player
                ] = reward;
                break;
            }
        }
    }

    /**
     * @notice Check if hook has specific permission
     */
    function _hasHookPermission(
        address hookContract,
        uint256 permission
    ) internal view returns (bool) {
        try IRaceHook(hookContract).getHookPermissions() returns (
            uint8 permissions
        ) {
            return (permissions & permission) != 0;
        } catch {
            return false;
        }
    }

    /**
     * @notice Calculate QUACK reward based on participant position
     * @param raceId The race ID
     * @param participantIdx The participant index
     * @return quackReward Amount of QUACK to reward
     */
    function _calculateQuackReward(
        uint256 raceId,
        uint256 participantIdx
    ) internal view returns (uint256 quackReward) {
        uint256 position = raceParticipants[raceId][participantIdx].position;

        if (position == 0) {
            // Race not finished or invalid position
            return 0;
        }

        if (position == 1) {
            // Winner gets the highest reward
            return winnerQuackReward;
        } else if (position == 2) {
            // Second place gets 60% of winner reward
            return (winnerQuackReward * 60) / 100;
        } else if (position == 3) {
            // Third place gets 30% of winner reward
            return (winnerQuackReward * 30) / 100;
        } else {
            // All other participants get base participation reward
            return participantQuackReward;
        }
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Update factory address (owner only)
     * @param _newFactory New factory address
     * @dev Needed for proper testing setup
     */
    function setFactory(address _newFactory) external onlyOwner {
        require(_newFactory != address(0), "RaceCore: Invalid factory address");
        factory = _newFactory;
        emit FactoryUpdated(factory, _newFactory);
    }

    event FactoryUpdated(
        address indexed oldFactory,
        address indexed newFactory
    );

    function updateRewardShares(
        uint256 _winnerShare,
        uint256 _secondShare,
        uint256 _thirdShare
    ) external onlyOwner {
        require(
            _winnerShare + _secondShare + _thirdShare <= 10000,
            "RaceCore: Invalid shares"
        );
        defaultWinnerShare = _winnerShare;
        defaultSecondShare = _secondShare;
        defaultThirdShare = _thirdShare;
    }

    function updatePlatformFee(uint256 _platformFee) external onlyOwner {
        require(_platformFee <= 1000, "RaceCore: Fee too high"); // Max 10%
        platformFee = _platformFee;
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice Emergency withdraw (owner only, when paused)
     */
    function emergencyWithdraw(
        address to,
        uint256 amount
    ) external onlyOwner whenPaused {
        require(duckToken.transfer(to, amount), "RaceCore: Transfer failed");
    }
}

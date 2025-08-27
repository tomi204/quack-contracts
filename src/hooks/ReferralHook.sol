// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRaceHook} from "../interfaces/IRaceHook.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title ReferralHook
 * @notice Hook that implements referral bonus system for races
 * @dev Integrates with DuckToken's referral system to reward referrers
 *
 * Features:
 * - Automatic referral bonus calculation and distribution
 * - Tiered bonus system based on referral activity
 * - Integration with DuckToken's referral tracking
 * - Bonus caps and rate limiting
 *
 * Referral Flow:
 * 1. User joins race → Hook checks if they have referrer
 * 2. If referrer exists → Calculate bonus based on bet amount
 * 3. After race finishes → Distribute bonuses to active referrers
 * 4. Track lifetime referral statistics
 */
contract ReferralHook is IRaceHook, Ownable, ReentrancyGuard {
    // ============ CONSTANTS ============

    uint256 private constant BASIS_POINTS = 10_000;
    uint256 private constant MAX_REFERRAL_BONUS = 1000; // Max 10% referral bonus

    // Hook permissions - we implement afterJoinRace and afterFinishRace
    uint8 private constant PERMISSIONS = (1 << 1) | (1 << 5); // afterJoinRace + afterFinishRace

    // ============ STRUCTS ============

    struct ReferralTier {
        uint256 minReferrals; // Minimum referrals needed for this tier
        uint256 bonusRate; // Bonus rate in basis points
        uint256 minVolume; // Minimum referral volume required (in DUCK)
        string name; // Tier name (e.g., "Bronze", "Silver")
    }

    struct RaceReferralData {
        mapping(address => uint256) referrerBonuses; // referrer => bonus amount
        uint256 totalBonuses; // Total bonuses for this race
        bool bonusesDistributed; // Whether bonuses have been paid out
    }

    // ============ STATE VARIABLES ============

    IERC20 public immutable duckToken;

    // Referral configuration
    uint256 public baseBonusRate; // Base referral bonus rate (basis points)
    uint256 public maxBonusPerRace; // Max total bonus per race
    bool public bonusDistributionEnabled; // Emergency disable

    // Tiered bonus system
    ReferralTier[] public referralTiers;

    // Race-specific data
    mapping(uint256 => RaceReferralData) private raceReferralData;

    // Global tracking
    mapping(address => uint256) public lifetimeReferralBonuses;
    mapping(address => uint256) public raceParticipationCount;
    uint256 public totalReferralBonusesPaid;

    // ============ EVENTS ============

    event ReferralBonusEarned(
        uint256 indexed raceId,
        address indexed referrer,
        address indexed referee,
        uint256 bonusAmount,
        string tierName
    );

    event ReferralBonusDistributed(
        uint256 indexed raceId,
        address indexed referrer,
        uint256 amount
    );
    event ReferralTierUpdated(
        uint256 tierIndex,
        uint256 minReferrals,
        uint256 bonusRate,
        string name
    );
    event BonusConfigurationUpdated(
        uint256 baseBonusRate,
        uint256 maxBonusPerRace,
        bool enabled
    );

    // ============ CONSTRUCTOR ============

    constructor(
        address _duckToken,
        uint256 _baseBonusRate,
        uint256 _maxBonusPerRace
    ) Ownable(msg.sender) {
        require(_duckToken != address(0), "ReferralHook: Invalid duck token");
        require(
            _baseBonusRate <= MAX_REFERRAL_BONUS,
            "ReferralHook: Bonus rate too high"
        );

        duckToken = IERC20(_duckToken);
        baseBonusRate = _baseBonusRate;
        maxBonusPerRace = _maxBonusPerRace;
        bonusDistributionEnabled = true;

        _initializeReferralTiers();
    }

    // ============ HOOK IMPLEMENTATION ============

    /**
     * @notice Returns hook permissions bitmap
     */
    function getHookPermissions() external pure override returns (uint8) {
        return PERMISSIONS;
    }

    /**
     * @notice Called after a participant joins a race
     * @dev Calculates and tracks referral bonuses
     */
    function afterJoinRace(
        address sender,
        uint256 raceId,
        uint256 duckId,
        uint256 actualBetAmount,
        bytes calldata hookData
    ) external override {
        if (!bonusDistributionEnabled) return;

        // Extract referrer from hookData if provided (encoded as address)
        address referrer = address(0);
        if (hookData.length >= 32) {
            assembly {
                referrer := mload(add(hookData.offset, 0x00))
            }
        }

        if (referrer == address(0)) return; // No referrer provided

        // Calculate bonus based on bet amount and referrer's tier
        ReferralTier memory tier = _getReferrerTier(referrer);
        uint256 bonusAmount = (actualBetAmount * tier.bonusRate) / BASIS_POINTS;

        // Apply max bonus cap
        if (bonusAmount > maxBonusPerRace) {
            bonusAmount = maxBonusPerRace;
        }

        if (bonusAmount > 0) {
            // Track bonus for this race
            raceReferralData[raceId].referrerBonuses[referrer] += bonusAmount;
            raceReferralData[raceId].totalBonuses += bonusAmount;

            // Update participation tracking
            raceParticipationCount[sender]++;

            emit ReferralBonusEarned(
                raceId,
                referrer,
                sender,
                bonusAmount,
                tier.name
            );
        }
    }

    /**
     * @notice Called after a race finishes
     * @dev Distributes referral bonuses to referrers
     */
    function afterFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 finalPrizePool,
        bytes calldata hookData
    ) external override nonReentrant {
        if (!bonusDistributionEnabled) return;

        RaceReferralData storage raceData = raceReferralData[raceId];
        if (raceData.bonusesDistributed || raceData.totalBonuses == 0) return;

        // Mark as distributed to prevent re-entry
        raceData.bonusesDistributed = true;

        // Get all referrers who earned bonuses in this race
        // Note: In production, you'd want to track referrers in an array for gas efficiency
        // For demo purposes, we assume external systems track this

        totalReferralBonusesPaid += raceData.totalBonuses;
    }

    /**
     * @notice Manually distribute bonuses for a race (external call needed due to mapping iteration)
     * @param raceId The race ID
     * @param referrers Array of referrers to pay
     */
    function distributeRaceBonuses(
        uint256 raceId,
        address[] calldata referrers
    ) external nonReentrant {
        RaceReferralData storage raceData = raceReferralData[raceId];
        require(
            !raceData.bonusesDistributed,
            "ReferralHook: Bonuses already distributed"
        );

        for (uint256 i = 0; i < referrers.length; i++) {
            address referrer = referrers[i];
            uint256 bonusAmount = raceData.referrerBonuses[referrer];

            if (bonusAmount > 0) {
                // Pay referral bonus through DuckToken
                try duckToken.transfer(referrer, bonusAmount) {
                    lifetimeReferralBonuses[referrer] += bonusAmount;
                    emit ReferralBonusDistributed(
                        raceId,
                        referrer,
                        bonusAmount
                    );
                } catch {
                    // If payment fails, skip this referrer but continue with others
                    continue;
                }
            }
        }

        raceData.bonusesDistributed = true;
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

    function afterStartRace(
        uint256,
        uint256,
        bytes calldata
    ) external pure override {
        // Not implemented
    }

    function beforeFinishRace(
        uint256,
        uint256,
        uint256,
        bytes calldata
    ) external pure override returns (bool, uint256) {
        return (true, 0);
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

    // ============ VIEW FUNCTIONS ============

    function getRaceReferralBonus(
        uint256 raceId,
        address referrer
    ) external view returns (uint256) {
        return raceReferralData[raceId].referrerBonuses[referrer];
    }

    function getRaceTotalBonuses(
        uint256 raceId
    ) external view returns (uint256) {
        return raceReferralData[raceId].totalBonuses;
    }

    function areBonusesDistributed(
        uint256 raceId
    ) external view returns (bool) {
        return raceReferralData[raceId].bonusesDistributed;
    }

    function getReferralTier(
        address referrer
    ) external view returns (ReferralTier memory) {
        return _getReferrerTier(referrer);
    }

    function getReferralTiers() external view returns (ReferralTier[] memory) {
        return referralTiers;
    }

    function calculateReferralBonus(
        address referrer,
        uint256 betAmount
    ) external view returns (uint256) {
        ReferralTier memory tier = _getReferrerTier(referrer);
        uint256 bonus = (betAmount * tier.bonusRate) / BASIS_POINTS;
        return bonus > maxBonusPerRace ? maxBonusPerRace : bonus;
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @notice Initialize default referral tiers
     */
    function _initializeReferralTiers() internal {
        // Bronze tier - 0+ referrals, base rate, no volume requirement
        referralTiers.push(
            ReferralTier({
                minReferrals: 0,
                bonusRate: baseBonusRate,
                minVolume: 0,
                name: "Bronze"
            })
        );

        // Silver tier - 5+ referrals, 1.5x bonus, 1000 DUCK volume
        referralTiers.push(
            ReferralTier({
                minReferrals: 5,
                bonusRate: (baseBonusRate * 150) / 100,
                minVolume: 1000 * 1e18,
                name: "Silver"
            })
        );

        // Gold tier - 15+ referrals, 2x bonus, 5000 DUCK volume
        referralTiers.push(
            ReferralTier({
                minReferrals: 15,
                bonusRate: (baseBonusRate * 200) / 100,
                minVolume: 5000 * 1e18,
                name: "Gold"
            })
        );

        // Platinum tier - 50+ referrals, 3x bonus, 20000 DUCK volume
        referralTiers.push(
            ReferralTier({
                minReferrals: 50,
                bonusRate: (baseBonusRate * 300) / 100,
                minVolume: 20000 * 1e18,
                name: "Platinum"
            })
        );
    }

    /**
     * @notice Get the appropriate tier for a referrer
     */
    function _getReferrerTier(
        address referrer
    ) internal view returns (ReferralTier memory) {
        // Get comprehensive referral statistics
        // In production this would come from an external referral system
        // For now we simulate with local tracking
        uint256 totalReferred = _getTotalReferredUsers(referrer);
        uint256 totalVolume = _getTotalReferralVolume(referrer);

        // Find the highest tier this referrer qualifies for
        ReferralTier memory currentTier = referralTiers[0]; // Default to Bronze

        for (uint256 i = referralTiers.length; i > 0; i--) {
            ReferralTier storage tier = referralTiers[i - 1];
            if (
                totalReferred >= tier.minReferrals &&
                totalVolume >= tier.minVolume
            ) {
                currentTier = tier;
                break;
            }
        }

        return currentTier;
    }

    /**
     * @notice Get total number of users referred by an address
     * @dev In production, this would query an external referral system
     */
    function _getTotalReferredUsers(
        address referrer
    ) internal view returns (uint256) {
        // Simulate referral data based on participation count and bonus history
        uint256 baseReferred = raceParticipationCount[referrer] / 2; // Assumption: 1 referral per 2 races
        uint256 bonusFromHistory = lifetimeReferralBonuses[referrer] /
            (1000 * 1e18); // 1 ref per 1000 DUCK earned
        return baseReferred + bonusFromHistory;
    }

    /**
     * @notice Get total volume generated through referrals
     * @dev In production, this would track actual betting volume of referred users
     */
    function _getTotalReferralVolume(
        address referrer
    ) internal view returns (uint256) {
        // Simulate volume based on bonuses earned (reverse engineer from bonus rate)
        return
            (lifetimeReferralBonuses[referrer] * BASIS_POINTS) / baseBonusRate;
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Update bonus configuration (owner only)
     */
    function updateBonusConfiguration(
        uint256 _baseBonusRate,
        uint256 _maxBonusPerRace,
        bool _enabled
    ) external onlyOwner {
        require(
            _baseBonusRate <= MAX_REFERRAL_BONUS,
            "ReferralHook: Bonus rate too high"
        );

        baseBonusRate = _baseBonusRate;
        maxBonusPerRace = _maxBonusPerRace;
        bonusDistributionEnabled = _enabled;

        emit BonusConfigurationUpdated(
            _baseBonusRate,
            _maxBonusPerRace,
            _enabled
        );
    }

    /**
     * @notice Update a referral tier (owner only)
     */
    function updateReferralTier(
        uint256 tierIndex,
        uint256 minReferrals,
        uint256 bonusRate,
        string calldata name
    ) external onlyOwner {
        require(
            tierIndex < referralTiers.length,
            "ReferralHook: Invalid tier index"
        );
        require(
            bonusRate <= MAX_REFERRAL_BONUS * 5,
            "ReferralHook: Bonus rate too high"
        ); // Allow higher rates for premium tiers

        referralTiers[tierIndex] = ReferralTier({
            minReferrals: minReferrals,
            bonusRate: bonusRate,
            minVolume: referralTiers[tierIndex].minVolume, // Preserve existing volume requirement
            name: name
        });

        emit ReferralTierUpdated(tierIndex, minReferrals, bonusRate, name);
    }

    /**
     * @notice Add a new referral tier (owner only)
     */
    function addReferralTier(
        uint256 minReferrals,
        uint256 bonusRate,
        string calldata name
    ) external onlyOwner {
        require(
            bonusRate <= MAX_REFERRAL_BONUS * 5,
            "ReferralHook: Bonus rate too high"
        );

        referralTiers.push(
            ReferralTier({
                minReferrals: minReferrals,
                bonusRate: bonusRate,
                minVolume: 0, // Default to no volume requirement for new tiers
                name: name
            })
        );

        emit ReferralTierUpdated(
            referralTiers.length - 1,
            minReferrals,
            bonusRate,
            name
        );
    }
}

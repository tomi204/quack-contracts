// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRaceHook} from "../interfaces/IRaceHook.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title FeeHook
 * @notice Simple hook that adds additional fees to races
 * @dev Demonstrates basic hook functionality with fee collection
 *
 * Features:
 * - Configurable additional fees (% of bet amount)
 * - Fee collection to specified recipient
 * - Platform revenue sharing
 * - Emergency fee adjustment
 *
 * Use Cases:
 * - Premium races with higher platform fees
 * - Special event races with event organizer fees
 * - Tournament races with prize pool augmentation
 */
contract FeeHook is IRaceHook, Ownable, ReentrancyGuard {
    // ============ CONSTANTS ============

    uint256 private constant BASIS_POINTS = 10_000;
    uint256 private constant MAX_ADDITIONAL_FEE = 2000; // Max 20% additional fee

    // Hook permissions - we implement beforeJoinRace and beforeFinishRace
    uint8 private constant PERMISSIONS = (1 << 0) | (1 << 4); // beforeJoinRace + beforeFinishRace

    // ============ STATE VARIABLES ============

    IERC20 public immutable duckToken;

    // Fee configuration
    uint256 public additionalFeeRate; // Basis points (e.g., 500 = 5%)
    address public feeRecipient; // Where additional fees go
    bool public augmentPrizePool; // Whether to add fees to prize pool or extract them

    // Fee tracking
    mapping(uint256 => uint256) public collectedFees; // raceId => fees collected
    uint256 public totalFeesCollected;

    // ============ EVENTS ============

    event AdditionalFeeCollected(
        uint256 indexed raceId,
        address indexed participant,
        uint256 feeAmount
    );
    event PrizePoolAugmented(uint256 indexed raceId, uint256 augmentAmount);
    event FeeConfigurationUpdated(
        uint256 feeRate,
        address feeRecipient,
        bool augmentPrizePool
    );

    // ============ CONSTRUCTOR ============

    constructor(
        address _duckToken,
        uint256 _additionalFeeRate,
        address _feeRecipient,
        bool _augmentPrizePool
    ) Ownable(msg.sender) {
        require(_duckToken != address(0), "FeeHook: Invalid duck token");
        require(_feeRecipient != address(0), "FeeHook: Invalid fee recipient");
        require(
            _additionalFeeRate <= MAX_ADDITIONAL_FEE,
            "FeeHook: Fee rate too high"
        );

        duckToken = IERC20(_duckToken);
        additionalFeeRate = _additionalFeeRate;
        feeRecipient = _feeRecipient;
        augmentPrizePool = _augmentPrizePool;
    }

    // ============ HOOK IMPLEMENTATION ============

    /**
     * @notice Returns hook permissions bitmap
     */
    function getHookPermissions() external pure override returns (uint8) {
        return PERMISSIONS;
    }

    /**
     * @notice Called before a participant joins a race
     * @dev Adds additional fee to the bet amount
     */
    function beforeJoinRace(
        address sender,
        uint256 raceId,
        uint256 /* duckId */,
        uint256 betAmount,
        bytes calldata /* hookData */
    ) external override returns (bool success, uint256 newBetAmount) {
        // Calculate additional fee
        uint256 additionalFee = (betAmount * additionalFeeRate) / BASIS_POINTS;

        if (additionalFee > 0) {
            // Transfer additional fee from sender to this contract
            require(
                duckToken.transferFrom(sender, address(this), additionalFee),
                "FeeHook: Additional fee transfer failed"
            );

            // Track fee collection
            collectedFees[raceId] += additionalFee;
            totalFeesCollected += additionalFee;

            emit AdditionalFeeCollected(raceId, sender, additionalFee);

            if (augmentPrizePool) {
                // Add fee to bet amount (increases prize pool)
                newBetAmount = betAmount + additionalFee;
            } else {
                // Keep original bet amount (fee goes to recipient)
                newBetAmount = betAmount;

                // Transfer fee to recipient immediately
                require(
                    duckToken.transfer(feeRecipient, additionalFee),
                    "FeeHook: Fee transfer to recipient failed"
                );
            }
        } else {
            newBetAmount = betAmount;
        }

        success = true;
    }

    /**
     * @notice Called before a race finishes
     * @dev If augmenting prize pool, transfer collected fees to prize pool
     */
    function beforeFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 totalPrizePool,
        bytes calldata hookData
    ) external override returns (bool success, uint256 newPrizePool) {
        uint256 raceFeesCollected = collectedFees[raceId];

        if (augmentPrizePool && raceFeesCollected > 0) {
            // Add collected fees to prize pool
            newPrizePool = totalPrizePool + raceFeesCollected;

            // Transfer the fees to the race core (caller)
            require(
                duckToken.transfer(msg.sender, raceFeesCollected),
                "FeeHook: Prize pool augmentation transfer failed"
            );

            emit PrizePoolAugmented(raceId, raceFeesCollected);

            // Clear the collected fees for this race
            collectedFees[raceId] = 0;
        } else {
            newPrizePool = totalPrizePool;
        }

        success = true;
    }

    // ============ UNUSED HOOK FUNCTIONS ============

    function afterJoinRace(
        address,
        uint256,
        uint256,
        uint256,
        bytes calldata
    ) external pure override {
        // Not implemented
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

    function afterFinishRace(
        uint256,
        uint256,
        uint256,
        bytes calldata
    ) external pure override {
        // Not implemented
    }

    function beforeClaimRewards(
        address,
        uint256,
        uint256,
        bytes calldata
    ) external pure override returns (bool, uint256) {
        return (true, 0); // No reward modification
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

    function getCollectedFees(uint256 raceId) external view returns (uint256) {
        return collectedFees[raceId];
    }

    function calculateAdditionalFee(
        uint256 betAmount
    ) external view returns (uint256) {
        return (betAmount * additionalFeeRate) / BASIS_POINTS;
    }

    function getTotalFeesCollected() external view returns (uint256) {
        return totalFeesCollected;
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Update fee configuration (owner only)
     * @param _feeRate New fee rate in basis points
     * @param _feeRecipient New fee recipient address
     * @param _augmentPrizePool Whether to augment prize pool or extract fees
     */
    function updateFeeConfiguration(
        uint256 _feeRate,
        address _feeRecipient,
        bool _augmentPrizePool
    ) external onlyOwner {
        require(_feeRate <= MAX_ADDITIONAL_FEE, "FeeHook: Fee rate too high");
        require(_feeRecipient != address(0), "FeeHook: Invalid fee recipient");

        additionalFeeRate = _feeRate;
        feeRecipient = _feeRecipient;
        augmentPrizePool = _augmentPrizePool;

        emit FeeConfigurationUpdated(
            _feeRate,
            _feeRecipient,
            _augmentPrizePool
        );
    }

    /**
     * @notice Emergency withdraw of stuck tokens (owner only)
     * @param to Recipient address
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address to, uint256 amount) external onlyOwner {
        require(to != address(0), "FeeHook: Invalid recipient");
        require(duckToken.transfer(to, amount), "FeeHook: Transfer failed");
    }

    /**
     * @notice Get contract balance of DUCK tokens
     */
    function getBalance() external view returns (uint256) {
        return duckToken.balanceOf(address(this));
    }
}

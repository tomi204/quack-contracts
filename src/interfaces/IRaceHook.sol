// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IRaceCore} from "./IRaceCore.sol";

/**
 * @title IRaceHook
 * @notice Base interface for all race hooks - modular business logic
 * @dev Inspired by Uniswap v4 hook architecture
 */
interface IRaceHook {
    // ============ HOOK PERMISSIONS ============

    /**
     * @notice Returns a bitmap of hook permissions
     * @return permissions Bitmap indicating which hooks are implemented
     * Bit positions:
     * - 0: beforeJoinRace
     * - 1: afterJoinRace
     * - 2: beforeStartRace
     * - 3: afterStartRace
     * - 4: beforeFinishRace
     * - 5: afterFinishRace
     * - 6: beforeClaimRewards
     * - 7: afterClaimRewards
     */
    function getHookPermissions() external pure returns (uint8 permissions);

    // ============ HOOK FUNCTIONS ============

    /**
     * @notice Called before a participant joins a race
     * @param sender The address attempting to join
     * @param raceId The race being joined
     * @param duckId The duck ID being entered
     * @param betAmount The bet amount
     * @param hookData Custom hook data
     * @return success Whether to allow the join
     * @return newBetAmount Modified bet amount (if hook changes it)
     */
    function beforeJoinRace(
        address sender,
        uint256 raceId,
        uint256 duckId,
        uint256 betAmount,
        bytes calldata hookData
    ) external returns (bool success, uint256 newBetAmount);

    /**
     * @notice Called after a participant successfully joins a race
     * @param sender The participant who joined
     * @param raceId The race joined
     * @param duckId The duck ID entered
     * @param actualBetAmount The final bet amount
     * @param hookData Custom hook data
     */
    function afterJoinRace(
        address sender,
        uint256 raceId,
        uint256 duckId,
        uint256 actualBetAmount,
        bytes calldata hookData
    ) external;

    /**
     * @notice Called before a race starts
     * @param raceId The race starting
     * @param participantCount Number of participants
     * @param hookData Custom hook data
     * @return success Whether to allow race start
     */
    function beforeStartRace(
        uint256 raceId,
        uint256 participantCount,
        bytes calldata hookData
    ) external returns (bool success);

    /**
     * @notice Called after a race starts
     * @param raceId The race that started
     * @param participantCount Final participant count
     * @param hookData Custom hook data
     */
    function afterStartRace(
        uint256 raceId,
        uint256 participantCount,
        bytes calldata hookData
    ) external;

    /**
     * @notice Called before a race finishes
     * @param raceId The race finishing
     * @param winnerDuckId The proposed winner
     * @param totalPrizePool The total prize pool
     * @param hookData Custom hook data
     * @return success Whether to allow the finish
     * @return newPrizePool Modified prize pool (after fees/revenue share)
     */
    function beforeFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 totalPrizePool,
        bytes calldata hookData
    ) external returns (bool success, uint256 newPrizePool);

    /**
     * @notice Called after a race finishes
     * @param raceId The race that finished
     * @param winnerDuckId The winning duck
     * @param finalPrizePool The final prize pool distributed
     * @param hookData Custom hook data
     */
    function afterFinishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256 finalPrizePool,
        bytes calldata hookData
    ) external;

    /**
     * @notice Called before rewards are claimed
     * @param claimer The address claiming rewards
     * @param raceId The race being claimed from
     * @param rewardAmount The reward amount to claim
     * @param hookData Custom hook data
     * @return success Whether to allow the claim
     * @return newRewardAmount Modified reward amount
     */
    function beforeClaimRewards(
        address claimer,
        uint256 raceId,
        uint256 rewardAmount,
        bytes calldata hookData
    ) external returns (bool success, uint256 newRewardAmount);

    /**
     * @notice Called after rewards are successfully claimed
     * @param claimer The address that claimed
     * @param raceId The race claimed from
     * @param actualAmount The actual amount claimed
     * @param hookData Custom hook data
     */
    function afterClaimRewards(
        address claimer,
        uint256 raceId,
        uint256 actualAmount,
        bytes calldata hookData
    ) external;
}

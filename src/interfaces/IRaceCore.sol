// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title IRaceCore
 * @notice Core interface for QuackDerby race system
 * @dev Modular design inspired by Uniswap v4 - small core, extensible hooks
 *
 * Token Architecture:
 * - DUCK: DuckChain native token, used for entry fees and betting
 * - QUACK: Our governance/rewards token, minted for winners and referrals
 */
interface IRaceCore {
    // ============ STRUCTS ============

    struct RaceParams {
        uint256 raceId;
        uint256 entryFee; // Cost in $DUCK to enter
        uint256 startTime; // Race start timestamp
        uint256 duration; // Race duration in seconds
        uint8 maxParticipants; // Max ducks in race
        address hookContract; // Hook for custom logic
        bool isActive; // Race status
        bytes hookData; // Hook-specific parameters
    }

    struct Participant {
        address player;
        uint256 duckId; // NFT ID or unique duck identifier
        uint256 betAmount; // Amount of $DUCK bet on this duck
        uint256 position; // Final race position (0 = not finished)
        bool hasClaimed; // Whether rewards were claimed
    }

    struct RaceResult {
        uint256 raceId;
        uint256 winnerDuckId;
        uint256 totalPrizePool;
        uint256 timestamp;
        address winner;
        uint256[] finalPositions; // Ordered duck IDs by position
    }

    // ============ EVENTS ============

    event RaceCreated(
        uint256 indexed raceId,
        uint256 entryFee,
        uint256 startTime,
        address indexed hookContract
    );

    event ParticipantJoined(
        uint256 indexed raceId,
        address indexed player,
        uint256 duckId,
        uint256 betAmount
    );

    event RaceStarted(uint256 indexed raceId, uint256 participantCount);

    event RaceFinished(
        uint256 indexed raceId,
        uint256 winnerDuckId,
        address indexed winner,
        uint256 prizePool
    );

    event RewardsClaimed(
        uint256 indexed raceId,
        address indexed player,
        uint256 amount
    );

    // ============ CORE FUNCTIONS ============

    /**
     * @notice Join a race with a duck and bet amount
     * @param raceId The race to join
     * @param duckId The duck NFT/ID participating
     * @param betAmount Additional bet beyond entry fee
     */
    function joinRace(
        uint256 raceId,
        uint256 duckId,
        uint256 betAmount
    ) external;

    /**
     * @notice Start a race (can be automated or manual)
     * @param raceId The race to start
     */
    function startRace(uint256 raceId) external;

    /**
     * @notice Finish a race and determine winner
     * @param raceId The race to finish
     * @param winnerDuckId The winning duck
     * @param finalPositions Array of duck IDs ordered by finish position
     */
    function finishRace(
        uint256 raceId,
        uint256 winnerDuckId,
        uint256[] calldata finalPositions
    ) external;

    /**
     * @notice Claim rewards after race completion
     * @param raceId The completed race
     */
    function claimRewards(uint256 raceId) external;

    // ============ VIEW FUNCTIONS ============

    function getRaceParams(
        uint256 raceId
    ) external view returns (RaceParams memory);

    function getRaceParticipants(
        uint256 raceId
    ) external view returns (Participant[] memory);

    function getRaceResult(
        uint256 raceId
    ) external view returns (RaceResult memory);

    function getParticipantReward(
        uint256 raceId,
        address participant
    ) external view returns (uint256);

    function isRaceActive(uint256 raceId) external view returns (bool);
}

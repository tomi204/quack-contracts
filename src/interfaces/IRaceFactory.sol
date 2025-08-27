// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IRaceCore} from "./IRaceCore.sol";

/**
 * @title IRaceFactory
 * @notice Factory interface for creating and managing races
 * @dev Handles race deployment, templates, and global settings
 */
interface IRaceFactory {
    // ============ STRUCTS ============

    struct RaceTemplate {
        string name; // Template name (e.g., "Speed Race", "Endurance")
        uint256 defaultEntryFee; // Default entry fee in $DUCK
        uint256 defaultDuration; // Default race duration
        uint8 defaultMaxParticipants;
        address defaultHook; // Default hook contract
        bool isActive; // Whether template is available
        bytes defaultHookData; // Default hook parameters
    }

    struct GlobalSettings {
        address duckToken; // $DUCK token contract (DuckChain native)
        address quackToken; // $QUACK token contract (our governance/rewards)
        address raceCore; // RaceCore implementation
        uint256 minEntryFee; // Minimum entry fee allowed (in DUCK)
        uint256 maxEntryFee; // Maximum entry fee allowed (in DUCK)
        uint256 creationFee; // Fee to create a race in $DUCK
        address feeRecipient; // Where creation fees go
        bool paused; // Global pause state
    }

    // ============ EVENTS ============

    event RaceCreated(
        uint256 indexed raceId,
        address indexed creator,
        string templateName,
        uint256 entryFee,
        address hookContract
    );

    event TemplateAdded(
        string indexed name,
        uint256 entryFee,
        address hookContract
    );

    event TemplateUpdated(string indexed name, bool isActive);

    event GlobalSettingsUpdated(
        address duckToken,
        address quackToken,
        uint256 creationFee,
        bool paused
    );

    // ============ RACE CREATION ============

    /**
     * @notice Create a new race using a template
     * @param templateName The template to use
     * @param customEntryFee Custom entry fee (0 to use default)
     * @param startTime When the race should start
     * @param customHook Custom hook contract (address(0) for default)
     * @param customHookData Custom hook parameters
     * @return raceId The ID of the created race
     */
    function createRace(
        string calldata templateName,
        uint256 customEntryFee,
        uint256 startTime,
        address customHook,
        bytes calldata customHookData
    ) external returns (uint256 raceId);

    /**
     * @notice Create a race with full custom parameters
     * @param entryFee Entry fee in $DUCK
     * @param startTime Race start time
     * @param duration Race duration in seconds
     * @param maxParticipants Maximum participants
     * @param hookContract Hook contract to use
     * @param hookData Hook-specific data
     * @return raceId The ID of the created race
     */
    function createCustomRace(
        uint256 entryFee,
        uint256 startTime,
        uint256 duration,
        uint8 maxParticipants,
        address hookContract,
        bytes calldata hookData
    ) external returns (uint256 raceId);

    // ============ TEMPLATE MANAGEMENT ============

    /**
     * @notice Add a new race template (admin only)
     * @param template The template configuration
     */
    function addTemplate(RaceTemplate calldata template) external;

    /**
     * @notice Update template status (admin only)
     * @param name Template name
     * @param isActive Whether template is available
     */
    function updateTemplate(string calldata name, bool isActive) external;

    // ============ VIEW FUNCTIONS ============

    function getTemplate(
        string calldata name
    ) external view returns (RaceTemplate memory);

    function getAllTemplates() external view returns (RaceTemplate[] memory);

    function getGlobalSettings() external view returns (GlobalSettings memory);

    function getRaceCount() external view returns (uint256);

    function isValidHook(address hookContract) external view returns (bool);

    // ============ ADMIN FUNCTIONS ============

    function updateGlobalSettings(GlobalSettings calldata settings) external;

    function pause() external;

    function unpause() external;
}

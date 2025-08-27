// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import {IRaceFactory} from "./interfaces/IRaceFactory.sol";
import {IRaceCore} from "./interfaces/IRaceCore.sol";
import {RaceCore} from "./RaceCore.sol";
import {IRaceHook} from "./interfaces/IRaceHook.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title RaceFactory
 * @notice Factory contract for creating and managing QuackDerby races
 * @dev Manages race templates, creation fees, and hook validation
 *
 * Key Features:
 * - Template-based race creation for consistency
 * - Custom race creation for flexibility
 * - Hook validation and whitelist system
 * - Creation fee collection and management
 * - Global pause/unpause capability
 *
 * Templates allow for:
 * - Speed Races (5 min, high entry fee)
 * - Endurance Races (30 min, medium entry fee)
 * - Community Races (custom settings)
 * - Special Event Races (with custom hooks)
 */
contract RaceFactory is IRaceFactory, Ownable, ReentrancyGuard, Pausable {
    // ============ STATE VARIABLES ============

    RaceCore public immutable raceCore;
    IERC20 public immutable duckToken;

    // Global settings
    GlobalSettings public globalSettings;

    // Template management
    mapping(string => RaceTemplate) public templates;
    string[] public templateNames;

    // Hook validation
    mapping(address => bool) public validHooks;
    address[] public hooksList;

    // Creation tracking
    mapping(address => uint256[]) public creatorRaces;
    uint256 public totalRacesCreated;

    // ============ EVENTS ============

    event HookValidated(address indexed hook, bool valid);
    event CreationFeeCollected(address indexed creator, uint256 amount);

    // ============ CONSTRUCTOR ============

    constructor(
        address _raceCore,
        address _duckToken,
        GlobalSettings memory _settings
    ) Ownable(msg.sender) {
        require(_raceCore != address(0), "RaceFactory: Invalid race core");
        require(_duckToken != address(0), "RaceFactory: Invalid duck token");
        require(
            _settings.feeRecipient != address(0),
            "RaceFactory: Invalid fee recipient"
        );

        raceCore = RaceCore(_raceCore);
        duckToken = IERC20(_duckToken);
        globalSettings = _settings;

        _initializeDefaultTemplates();
    }

    // ============ RACE CREATION ============

    /**
     * @notice Create a race using a predefined template
     * @param templateName The template to use
     * @param customEntryFee Custom entry fee (0 = use template default)
     * @param startTime When the race should start (must be in future)
     * @param customHook Custom hook (address(0) = use template default)
     * @param customHookData Custom hook parameters
     */
    function createRace(
        string calldata templateName,
        uint256 customEntryFee,
        uint256 startTime,
        address customHook,
        bytes calldata customHookData
    ) external override nonReentrant whenNotPaused returns (uint256 raceId) {
        RaceTemplate memory template = templates[templateName];
        require(template.isActive, "RaceFactory: Template not active");
        require(
            startTime > block.timestamp + 300,
            "RaceFactory: Start time too soon"
        ); // 5 min minimum

        // Collect creation fee
        if (globalSettings.creationFee > 0) {
            require(
                duckToken.transferFrom(
                    msg.sender,
                    globalSettings.feeRecipient,
                    globalSettings.creationFee
                ),
                "RaceFactory: Creation fee transfer failed"
            );
            emit CreationFeeCollected(msg.sender, globalSettings.creationFee);
        }

        // Determine final parameters
        uint256 entryFee = customEntryFee > 0
            ? customEntryFee
            : template.defaultEntryFee;
        address hookContract = customHook != address(0)
            ? customHook
            : template.defaultHook;
        bytes memory hookData = customHookData.length > 0
            ? customHookData
            : template.defaultHookData;

        // Validate parameters
        _validateRaceParameters(
            entryFee,
            template.defaultDuration,
            template.defaultMaxParticipants,
            hookContract
        );

        // Create race through core
        IRaceCore.RaceParams memory params = IRaceCore.RaceParams({
            raceId: 0, // Will be set by core
            entryFee: entryFee,
            startTime: startTime,
            duration: template.defaultDuration,
            maxParticipants: template.defaultMaxParticipants,
            hookContract: hookContract,
            isActive: true,
            hookData: hookData
        });

        raceId = raceCore.createRace(params);

        // Track creation
        creatorRaces[msg.sender].push(raceId);
        totalRacesCreated++;

        emit RaceCreated(
            raceId,
            msg.sender,
            templateName,
            entryFee,
            hookContract
        );
    }

    /**
     * @notice Create a race with fully custom parameters
     * @param entryFee Entry fee in $DUCK tokens
     * @param startTime Race start time
     * @param duration Race duration in seconds
     * @param maxParticipants Maximum number of participants
     * @param hookContract Hook contract address (can be address(0))
     * @param hookData Hook-specific initialization data
     */
    function createCustomRace(
        uint256 entryFee,
        uint256 startTime,
        uint256 duration,
        uint8 maxParticipants,
        address hookContract,
        bytes calldata hookData
    ) external override nonReentrant whenNotPaused returns (uint256 raceId) {
        require(
            startTime > block.timestamp + 300,
            "RaceFactory: Start time too soon"
        );
        require(
            duration >= 60 && duration <= 3600,
            "RaceFactory: Invalid duration"
        ); // 1 min to 1 hour

        // Collect creation fee (higher for custom races)
        uint256 customCreationFee = globalSettings.creationFee * 2; // 2x fee for custom races
        if (customCreationFee > 0) {
            require(
                duckToken.transferFrom(
                    msg.sender,
                    globalSettings.feeRecipient,
                    customCreationFee
                ),
                "RaceFactory: Creation fee transfer failed"
            );
            emit CreationFeeCollected(msg.sender, customCreationFee);
        }

        // Validate parameters
        _validateRaceParameters(
            entryFee,
            duration,
            maxParticipants,
            hookContract
        );

        // Create race
        IRaceCore.RaceParams memory params = IRaceCore.RaceParams({
            raceId: 0,
            entryFee: entryFee,
            startTime: startTime,
            duration: duration,
            maxParticipants: maxParticipants,
            hookContract: hookContract,
            isActive: true,
            hookData: hookData
        });

        raceId = raceCore.createRace(params);

        // Track creation
        creatorRaces[msg.sender].push(raceId);
        totalRacesCreated++;

        emit RaceCreated(raceId, msg.sender, "CUSTOM", entryFee, hookContract);
    }

    // ============ TEMPLATE MANAGEMENT ============

    /**
     * @notice Add a new race template (admin only)
     * @param template The template configuration
     */
    function addTemplate(
        RaceTemplate calldata template
    ) external override onlyOwner {
        require(
            bytes(template.name).length > 0,
            "RaceFactory: Empty template name"
        );
        require(
            !templates[template.name].isActive,
            "RaceFactory: Template already exists"
        );
        require(
            template.defaultEntryFee >= globalSettings.minEntryFee,
            "RaceFactory: Entry fee too low"
        );
        require(
            template.defaultEntryFee <= globalSettings.maxEntryFee,
            "RaceFactory: Entry fee too high"
        );

        // Validate hook if specified
        if (template.defaultHook != address(0)) {
            require(
                isValidHook(template.defaultHook),
                "RaceFactory: Invalid default hook"
            );
        }

        templates[template.name] = template;
        templateNames.push(template.name);

        emit TemplateAdded(
            template.name,
            template.defaultEntryFee,
            template.defaultHook
        );
    }

    /**
     * @notice Update template availability (admin only)
     * @param name Template name to update
     * @param isActive Whether template should be available for use
     */
    function updateTemplate(
        string calldata name,
        bool isActive
    ) external override onlyOwner {
        require(
            bytes(templates[name].name).length > 0,
            "RaceFactory: Template does not exist"
        );
        templates[name].isActive = isActive;
        emit TemplateUpdated(name, isActive);
    }

    // ============ HOOK MANAGEMENT ============

    /**
     * @notice Add a hook to the validated hooks list (admin only)
     * @param hookContract Hook contract address
     */
    function addValidHook(address hookContract) external onlyOwner {
        require(
            hookContract != address(0),
            "RaceFactory: Invalid hook address"
        );
        require(
            !validHooks[hookContract],
            "RaceFactory: Hook already validated"
        );

        // Validate hook implements interface correctly
        try IRaceHook(hookContract).getHookPermissions() returns (uint8) {
            validHooks[hookContract] = true;
            hooksList.push(hookContract);
            emit HookValidated(hookContract, true);
        } catch {
            revert("RaceFactory: Hook validation failed");
        }
    }

    /**
     * @notice Remove a hook from the validated list (admin only)
     * @param hookContract Hook contract address
     */
    function removeValidHook(address hookContract) external onlyOwner {
        require(validHooks[hookContract], "RaceFactory: Hook not validated");

        validHooks[hookContract] = false;

        // Remove from array (gas-intensive but admin-only)
        for (uint256 i = 0; i < hooksList.length; i++) {
            if (hooksList[i] == hookContract) {
                hooksList[i] = hooksList[hooksList.length - 1];
                hooksList.pop();
                break;
            }
        }

        emit HookValidated(hookContract, false);
    }

    // ============ VIEW FUNCTIONS ============

    function getTemplate(
        string calldata name
    ) external view override returns (RaceTemplate memory) {
        return templates[name];
    }

    function getAllTemplates()
        external
        view
        override
        returns (RaceTemplate[] memory)
    {
        RaceTemplate[] memory allTemplates = new RaceTemplate[](
            templateNames.length
        );
        for (uint256 i = 0; i < templateNames.length; i++) {
            allTemplates[i] = templates[templateNames[i]];
        }
        return allTemplates;
    }

    function getGlobalSettings()
        external
        view
        override
        returns (GlobalSettings memory)
    {
        return globalSettings;
    }

    function getRaceCount() external view override returns (uint256) {
        return totalRacesCreated;
    }

    function isValidHook(
        address hookContract
    ) public view override returns (bool) {
        if (hookContract == address(0)) return true; // No hook is valid
        return validHooks[hookContract];
    }

    function getCreatorRaces(
        address creator
    ) external view returns (uint256[] memory) {
        return creatorRaces[creator];
    }

    function getValidHooks() external view returns (address[] memory) {
        return hooksList;
    }

    function getActiveTemplateNames() external view returns (string[] memory) {
        // Count active templates
        uint256 activeCount = 0;
        for (uint256 i = 0; i < templateNames.length; i++) {
            if (templates[templateNames[i]].isActive) {
                activeCount++;
            }
        }

        // Build active templates array
        string[] memory activeNames = new string[](activeCount);
        uint256 index = 0;
        for (uint256 i = 0; i < templateNames.length; i++) {
            if (templates[templateNames[i]].isActive) {
                activeNames[index] = templateNames[i];
                index++;
            }
        }

        return activeNames;
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Update global settings (admin only)
     * @param settings New global settings
     */
    function updateGlobalSettings(
        GlobalSettings calldata settings
    ) external override onlyOwner {
        require(
            settings.feeRecipient != address(0),
            "RaceFactory: Invalid fee recipient"
        );
        require(
            settings.minEntryFee <= settings.maxEntryFee,
            "RaceFactory: Invalid fee range"
        );

        globalSettings = settings;
        emit GlobalSettingsUpdated(
            settings.duckToken,
            settings.quackToken,
            settings.creationFee,
            settings.paused
        );
    }

    /**
     * @notice Pause factory operations (admin only)
     */
    function pause() external override onlyOwner {
        _pause();
        globalSettings.paused = true;
    }

    /**
     * @notice Unpause factory operations (admin only)
     */
    function unpause() external override onlyOwner {
        _unpause();
        globalSettings.paused = false;
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @notice Initialize default race templates
     */
    function _initializeDefaultTemplates() internal {
        // Speed Race Template - Quick 5 minute races
        templates["SpeedRace"] = RaceTemplate({
            name: "SpeedRace",
            defaultEntryFee: 10 * 1e18, // 10 DUCK
            defaultDuration: 300, // 5 minutes
            defaultMaxParticipants: 8,
            defaultHook: address(0), // No hook initially
            isActive: true,
            defaultHookData: ""
        });
        templateNames.push("SpeedRace");

        // Endurance Race Template - Longer 30 minute races
        templates["EnduranceRace"] = RaceTemplate({
            name: "EnduranceRace",
            defaultEntryFee: 25 * 1e18, // 25 DUCK
            defaultDuration: 1800, // 30 minutes
            defaultMaxParticipants: 12,
            defaultHook: address(0),
            isActive: true,
            defaultHookData: ""
        });
        templateNames.push("EnduranceRace");

        // Community Race Template - Lower stakes, more participants
        templates["CommunityRace"] = RaceTemplate({
            name: "CommunityRace",
            defaultEntryFee: 5 * 1e18, // 5 DUCK
            defaultDuration: 600, // 10 minutes
            defaultMaxParticipants: 20,
            defaultHook: address(0),
            isActive: true,
            defaultHookData: ""
        });
        templateNames.push("CommunityRace");

        // High Stakes Race Template - Premium racing with higher fees
        templates["HighStakesRace"] = RaceTemplate({
            name: "HighStakesRace",
            defaultEntryFee: 100 * 1e18, // 100 DUCK
            defaultDuration: 900, // 15 minutes
            defaultMaxParticipants: 6,
            defaultHook: address(0),
            isActive: true,
            defaultHookData: ""
        });
        templateNames.push("HighStakesRace");
    }

    /**
     * @notice Validate race creation parameters
     */
    function _validateRaceParameters(
        uint256 entryFee,
        uint256 duration,
        uint8 maxParticipants,
        address hookContract
    ) internal view {
        require(
            entryFee >= globalSettings.minEntryFee,
            "RaceFactory: Entry fee too low"
        );
        require(
            entryFee <= globalSettings.maxEntryFee,
            "RaceFactory: Entry fee too high"
        );
        require(
            maxParticipants >= 2 && maxParticipants <= 50,
            "RaceFactory: Invalid participant count"
        );
        require(
            duration >= 60 && duration <= 3600,
            "RaceFactory: Invalid duration"
        );

        if (hookContract != address(0)) {
            require(
                isValidHook(hookContract),
                "RaceFactory: Invalid hook contract"
            );
        }
    }

    // ============ EMERGENCY FUNCTIONS ============

    /**
     * @notice Emergency function to update hook validity (if hook is compromised)
     * @param hookContract Hook to emergency disable
     */
    function emergencyDisableHook(address hookContract) external onlyOwner {
        validHooks[hookContract] = false;
        emit HookValidated(hookContract, false);
    }
}

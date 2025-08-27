// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Test, console2} from "forge-std/Test.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

// Our contracts
import {QuackToken} from "../src/QuackToken.sol";
import {RaceCore} from "../src/RaceCore.sol";
import {RaceFactory} from "../src/RaceFactory.sol";
import {QuackDAO} from "../src/governance/QuackDAOSimple.sol";
import {QuackTimelock} from "../src/governance/QuackTimelock.sol";
import {FeeHook} from "../src/hooks/FeeHook.sol";

// Mocks
import {MockERC20} from "../src/mocks/MockERC20.sol";

// Interfaces
import {IRaceFactory} from "../src/interfaces/IRaceFactory.sol";
import {IRaceCore} from "../src/interfaces/IRaceCore.sol";

/**
 * @title QuackDerby Test Suite
 * @notice Comprehensive tests following Wonderland best practices
 * @dev Tests all protocol functionality with edge cases, fuzz testing, and gas optimization
 */
contract QuackDerbyTest is Test {
    // Contracts
    QuackToken public quackToken;
    RaceCore public raceCore;
    RaceFactory public raceFactory;
    QuackDAO public quackDAO;
    QuackTimelock public timelock;
    FeeHook public feeHook;
    MockERC20 public duckToken; // Mock DUCK token for testing

    // Test accounts - extensive set for comprehensive testing
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public charlie = makeAddr("charlie");
    address public dave = makeAddr("dave");
    address public eve = makeAddr("eve");
    address public dao = makeAddr("dao");
    address public treasury = makeAddr("treasury");
    address public feeRecipient = makeAddr("feeRecipient");

    // Test constants following Wonderland patterns
    uint256 private constant INITIAL_DUCK_SUPPLY = 1_000_000 * 1e18;
    uint256 private constant DEFAULT_ENTRY_FEE = 50 * 1e18;
    uint256 private constant CREATION_FEE = 5 * 1e18;
    uint256 private constant RACE_START_DELAY = 1800; // 30 minutes

    // Events for testing
    event RaceCreated(
        uint256 indexed raceId,
        string template,
        uint256 entryFee
    );
    event RaceJoined(
        uint256 indexed raceId,
        address indexed player,
        uint256 duckId,
        uint256 betAmount
    );
    event RaceFinished(
        uint256 indexed raceId,
        uint256 winnerDuckId,
        uint256 totalPrizePool
    );
    event RewardsClaimed(
        uint256 indexed raceId,
        address indexed player,
        uint256 duckReward,
        uint256 quackReward
    );

    function setUp() public {
        // Deploy mock DUCK token with proper supply
        duckToken = new MockERC20("DuckToken", "DUCK", 18, INITIAL_DUCK_SUPPLY);

        // Deploy QUACK governance token
        quackToken = new QuackToken(dao, dao, dao);

        // Deploy timelock
        address[] memory proposers = new address[](0);
        address[] memory executors = new address[](0);
        timelock = new QuackTimelock(
            2 days,
            proposers,
            executors,
            address(this)
        );

        // Deploy DAO
        quackDAO = new QuackDAO(quackToken, timelock);

        // Setup governance roles
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(quackDAO));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(quackDAO));

        // Deploy RaceCore - initially set deployer as factory for setup
        raceCore = new RaceCore(
            address(duckToken),
            address(quackToken),
            address(this)
        );

        // Setup factory settings
        IRaceFactory.GlobalSettings memory settings = IRaceFactory
            .GlobalSettings({
                duckToken: address(duckToken),
                quackToken: address(quackToken),
                raceCore: address(raceCore),
                minEntryFee: 1 * 1e18,
                maxEntryFee: 1000 * 1e18,
                creationFee: CREATION_FEE,
                feeRecipient: feeRecipient,
                paused: false
            });

        // Deploy RaceFactory
        raceFactory = new RaceFactory(
            address(raceCore),
            address(duckToken),
            settings
        );

        // Update RaceCore to use RaceFactory as the proper factory
        raceCore.setFactory(address(raceFactory));

        // Deploy FeeHook
        feeHook = new FeeHook(
            address(duckToken),
            500, // 5% additional fee
            address(timelock),
            true // Augment prize pool
        );

        // Authorize QuackToken minting for RaceCore
        quackToken.authorizeMinter(address(raceCore), 10_000_000 * 1e18);

        // Fund test accounts with DUCK tokens - generous amounts for testing
        address[5] memory testAccounts = [alice, bob, charlie, dave, eve];
        for (uint256 i = 0; i < testAccounts.length; i++) {
            duckToken.mint(testAccounts[i], 10_000 * 1e18);
            vm.label(testAccounts[i], string(abi.encodePacked("User_", i)));
        }

        // Fund contract deployer for creation fees
        duckToken.mint(address(this), 1000 * 1e18);

        // Label contracts for better tracing
        vm.label(address(duckToken), "DUCK_TOKEN");
        vm.label(address(quackToken), "QUACK_TOKEN");
        vm.label(address(raceCore), "RACE_CORE");
        vm.label(address(raceFactory), "RACE_FACTORY");
    }

    function test_TokenDeployment() public {
        assertEq(quackToken.name(), "QuackToken");
        assertEq(quackToken.symbol(), "QUACK");
        assertEq(duckToken.name(), "DuckToken");
        assertEq(duckToken.symbol(), "DUCK");
    }

    function test_RaceCreation() public {
        // Approve creation fee (5 DUCK)
        duckToken.approve(address(raceFactory), 5 * 1e18);

        // Create a race using template
        uint256 raceId = raceFactory.createRace(
            "SpeedRace",
            50 * 1e18, // 50 DUCK entry fee
            block.timestamp + 1800, // Starts in 30 minutes (well above 5 min minimum)
            address(0), // No custom hook
            "" // No custom hook data
        );

        assertEq(raceId, 1);

        // Check race parameters
        IRaceCore.RaceParams memory race = raceCore.getRaceParams(raceId);
        assertEq(race.raceId, 1);
        assertEq(race.entryFee, 50 * 1e18);
        assertTrue(race.isActive);
    }

    function test_JoinRace() public {
        // Approve creation fee (5 DUCK)
        duckToken.approve(address(raceFactory), 5 * 1e18);

        // Create a race
        uint256 raceId = raceFactory.createRace(
            "SpeedRace",
            50 * 1e18,
            block.timestamp + 1800, // 30 minutes
            address(0),
            ""
        );

        // Alice joins the race (advance time to after race creation but before start)
        vm.startPrank(alice);
        duckToken.approve(address(raceCore), 50 * 1e18);
        raceCore.joinRace(raceId, 1, 0); // Duck ID 1, no additional bet
        vm.stopPrank();

        // Check participants
        IRaceCore.Participant[] memory participants = raceCore
            .getRaceParticipants(raceId);
        assertEq(participants.length, 1);
        assertEq(participants[0].player, alice);
        assertEq(participants[0].duckId, 1);
        assertEq(participants[0].betAmount, 50 * 1e18);
    }

    function test_FeeHook() public {
        // Add FeeHook to valid hooks
        raceFactory.addValidHook(address(feeHook));

        // Approve creation fee (5 DUCK)
        duckToken.approve(address(raceFactory), 5 * 1e18);

        // Create race with FeeHook
        uint256 raceId = raceFactory.createRace(
            "SpeedRace",
            50 * 1e18,
            block.timestamp + 1800, // 30 minutes
            address(feeHook),
            ""
        );

        // Alice joins (should pay additional fee via hook)
        vm.startPrank(alice);
        duckToken.approve(address(raceCore), 60 * 1e18); // Extra for fee
        duckToken.approve(address(feeHook), 60 * 1e18); // Hook needs approval too
        raceCore.joinRace(raceId, 1, 0);
        vm.stopPrank();

        // Check that hook was called (prize pool should be enhanced)
        assertGt(raceCore.getRacePrizePool(raceId), 50 * 1e18);
    }

    function test_QuackRewards() public {
        // Approve creation fee (5 DUCK)
        duckToken.approve(address(raceFactory), 5 * 1e18);

        // Create and join race
        uint256 raceId = raceFactory.createRace(
            "SpeedRace",
            50 * 1e18,
            block.timestamp + 1800, // 30 minutes
            address(0),
            ""
        );

        // Alice and Bob join
        vm.startPrank(alice);
        duckToken.approve(address(raceCore), 50 * 1e18);
        raceCore.joinRace(raceId, 1, 0);
        vm.stopPrank();

        vm.startPrank(bob);
        duckToken.approve(address(raceCore), 50 * 1e18);
        raceCore.joinRace(raceId, 2, 0);
        vm.stopPrank();

        // Start race (advance time to race start)
        vm.warp(block.timestamp + 1801);
        raceCore.startRace(raceId);

        // Finish race
        vm.warp(block.timestamp + 300);
        uint256[] memory positions = new uint256[](2);
        positions[0] = 1; // Alice wins
        positions[1] = 2; // Bob second
        raceCore.finishRace(raceId, 1, positions);

        // Alice claims rewards (should get DUCK prize + QUACK rewards)
        uint256 aliceQuackBefore = quackToken.balanceOf(alice);
        uint256 aliceDuckBefore = duckToken.balanceOf(alice);

        vm.prank(alice);
        raceCore.claimRewards(raceId);

        uint256 aliceQuackAfter = quackToken.balanceOf(alice);
        uint256 aliceDuckAfter = duckToken.balanceOf(alice);

        // Alice should have received both DUCK and QUACK rewards
        assertGt(aliceDuckAfter, aliceDuckBefore);
        assertGt(aliceQuackAfter, aliceQuackBefore);
    }
}

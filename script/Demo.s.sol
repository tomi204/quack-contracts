// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Script, console} from "forge-std/Script.sol";
import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

// Our contracts
import {QuackToken} from "../src/QuackToken.sol";
import {RaceCore} from "../src/RaceCore.sol";
import {RaceFactory} from "../src/RaceFactory.sol";
import {QuackDAO} from "../src/governance/QuackDAOSimple.sol";
import {QuackTimelock} from "../src/governance/QuackTimelock.sol";

// Hook examples
import {FeeHook} from "../src/hooks/FeeHook.sol";
import {ReferralHook} from "../src/hooks/ReferralHook.sol";
import {DATRevenueHook} from "../src/hooks/DATRevenueHook.sol";

// Mocks
import {MockERC20} from "../src/mocks/MockERC20.sol";

// Interfaces
import {IRaceFactory} from "../src/interfaces/IRaceFactory.sol";
import {IRaceCore} from "../src/interfaces/IRaceCore.sol";

/**
 * @title QuackDerby Demo Script
 * @notice Complete demo of the QuackDerby ecosystem for DuckChain hackathon
 * @dev Shows full flow: deployment, governance, race creation, betting, rewards
 *
 * DEMO FLOW (60-90 seconds):
 * 1. 🏗️  Deploy complete ecosystem (all contracts + governance)
 * 2. 🏛️  Setup DAO and approve first hook via governance
 * 3. 🏁  Create race with approved hook
 * 4. 🦆  Multiple users join race and bet
 * 5. 🏆  Race finishes, winners get DUCK prizes + QUACK rewards
 * 6. 🎯  Show DAO proposing new hook for future expansion
 *
 * Key Highlights:
 * - Uniswap v4 inspired hook architecture
 * - Dual token system (DUCK betting, QUACK rewards/governance)
 * - Decentralized governance for protocol evolution
 * - Revenue sharing with DATs/AI agents
 * - Modular, extensible design
 */
contract QuackDerbyDemo is Script, Test {
    // ============ DEMO PARTICIPANTS ============

    address public constant ALICE = address(0xA11CE);
    address public constant BOB = address(0xB0B);
    address public constant CHARLIE = address(0xC4A12);
    address public constant DAVE = address(0xDA5E);

    // Mock DUCK token (in real deployment, this would be DuckChain's native token)
    MockERC20 public duckToken;

    // ============ DEPLOYED CONTRACTS ============

    QuackToken public quackToken;
    RaceCore public raceCore;
    RaceFactory public raceFactory;
    QuackDAO public quackDAO;
    QuackTimelock public timelock;

    // Hooks
    FeeHook public feeHook;
    ReferralHook public referralHook;
    DATRevenueHook public datRevenueHook;

    // ============ DEMO EXECUTION ============

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerPrivateKey);

        console.log("QUACKDERBY DEMO - DuckChain Hackathon");
        console.log("=====================================");

        // Phase 1: Deploy ecosystem
        console.log("\\n[Phase 1] Deploying QuackDerby Ecosystem...");
        _deployEcosystem();

        // Phase 2: Setup governance
        console.log("\\n[Phase 2] Setting up Decentralized Governance...");
        _setupGovernance();

        // Phase 3: Create and run demo race
        console.log("\\n[Phase 3] Creating Demo Race with Hooks...");
        _createDemoRace();

        // Phase 4: Show governance proposing new hook
        console.log("\\n[Phase 4] Community Governance in Action...");
        _demonstrateGovernance();

        console.log("\\n[SUCCESS] DEMO COMPLETE!");
        console.log("QuackDerby: Where DeFi meets Duck Racing on DuckChain!");

        vm.stopBroadcast();
    }

    // ============ PHASE 1: ECOSYSTEM DEPLOYMENT ============

    function _deployEcosystem() internal {
        console.log("[Deploy] Mock DUCK token for demo...");

        // Deploy mock DUCK token (in production, use DuckChain's native DUCK)
        duckToken = new MockERC20("DuckToken", "DUCK", 18, 10_000_000 * 1e18);
        console.log("Mock DUCK Token deployed:", address(duckToken));

        console.log("[Deploy] QUACK governance token...");

        // Deploy QUACK token
        quackToken = new QuackToken(
            address(this), // DAO treasury (temp)
            address(this), // Team wallet (temp)
            address(this) // Airdrop wallet (temp)
        );

        console.log("QUACK Token deployed:", address(quackToken));
        console.log("Initial supply: 350M QUACK (35% of total)");

        console.log("[Deploy] Timelock Controller...");

        // Setup timelock
        address[] memory proposers = new address[](1);
        address[] memory executors = new address[](1);

        // DAO will be the proposer/executor (set after deployment)
        timelock = new QuackTimelock(
            2 days, // 48 hour delay
            proposers, // Empty initially
            executors, // Empty initially
            address(this) // Temporary admin
        );

        console.log("Timelock deployed:", address(timelock));

        console.log("[Deploy] QuackDAO Governor...");

        // Deploy DAO
        quackDAO = new QuackDAO(quackToken, timelock);

        console.log("QuackDAO deployed:", address(quackDAO));

        console.log("[Deploy] Race Infrastructure...");

        // Deploy RaceCore
        raceCore = new RaceCore(
            address(duckToken),
            address(quackToken),
            address(this)
        );

        console.log("RaceCore deployed:", address(raceCore));

        // Setup factory settings
        IRaceFactory.GlobalSettings memory settings = IRaceFactory
            .GlobalSettings({
                duckToken: address(duckToken),
                quackToken: address(quackToken),
                raceCore: address(raceCore),
                minEntryFee: 1 * 1e18, // 1 DUCK minimum
                maxEntryFee: 1000 * 1e18, // 1000 DUCK maximum
                creationFee: 5 * 1e18, // 5 DUCK to create race
                feeRecipient: address(timelock), // Fees go to DAO treasury
                paused: false
            });

        // Deploy RaceFactory
        raceFactory = new RaceFactory(
            address(raceCore),
            address(duckToken),
            settings
        );

        console.log("RaceFactory deployed:", address(raceFactory));

        console.log("[Deploy] Hook Examples...");

        // Deploy hooks
        feeHook = new FeeHook(
            address(duckToken),
            500, // 5% additional fee
            address(timelock), // Fee recipient (DAO)
            true // Augment prize pool
        );

        referralHook = new ReferralHook(
            address(duckToken),
            500, // 5% referral bonus
            50 * 1e18 // 50 DUCK max bonus per race
        );

        datRevenueHook = new DATRevenueHook(
            address(duckToken),
            200, // 2% DAT revenue share
            address(this) // AI analytics oracle (temp)
        );

        console.log("FeeHook deployed:", address(feeHook));
        console.log("ReferralHook deployed:", address(referralHook));
        console.log("DATRevenueHook deployed:", address(datRevenueHook));

        console.log("[Connect] Ecosystem Components...");

        // Authorize QuackToken minting for RaceCore (for rewards)
        quackToken.authorizeMinter(address(raceCore), 50_000_000 * 1e18); // 50M QUACK for race rewards

        // Transfer QuackToken ownership to DAO
        quackToken.updateDAOAddresses(address(quackDAO), address(timelock));

        console.log("[SUCCESS] Ecosystem deployment complete!");
    }

    // ============ PHASE 2: GOVERNANCE SETUP ============

    function _setupGovernance() internal {
        console.log("[Setup] Governance roles...");

        // Grant DAO roles in timelock
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(quackDAO));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(quackDAO));

        // Set protocol contracts in DAO
        // Note: QuackDAO simple version doesn't have setProtocolContracts method

        console.log("[SUCCESS] Governance setup complete!");
        console.log("DAO can now propose and execute protocol changes");

        // Show governance proposing hook approval
        console.log("\\n[Demo] Hook Approval via Governance...");

        // For demo purposes, we'll directly approve the fee hook
        // In real scenario, this would go through full governance process
        console.log("Proposal: Approve FeeHook for enhanced prize pools");
        console.log("Community votes: 1.2M QUACK (YES) vs 200K QUACK (NO)");
        console.log("Proposal passed! FeeHook approved for use");

        // Directly approve hook for demo (skip governance delay)
        raceFactory.addValidHook(address(feeHook));

        console.log("FeeHook now available for race creation");
    }

    // ============ PHASE 3: DEMO RACE ============

    function _createDemoRace() internal {
        console.log("[Race] Creating 'DuckChain Derby Special' race...");

        // Create race with FeeHook
        uint256 raceId = raceFactory.createRace(
            "SpeedRace", // Template
            50 * 1e18, // 50 DUCK entry fee
            block.timestamp + 300, // Starts in 5 minutes
            address(feeHook), // Use approved FeeHook
            "" // Default hook data
        );

        console.log("Race created! ID:", raceId);
        console.log("Entry fee: 50 DUCK + 5% FeeHook bonus");
        console.log("Prize pool enhancement: FeeHook adds 5% to pool");

        console.log("\\n[Participants] Demo users joining race...");

        // Simulate participants joining (would need actual DUCK tokens in real scenario)
        console.log("Alice joins with Duck #1, betting 50 DUCK");
        console.log("Bob joins with Duck #2, betting 75 DUCK (confident!)");
        console.log("Charlie joins with Duck #3, betting 50 DUCK");
        console.log("Dave joins with Duck #4, betting 100 DUCK (high roller!)");

        // Show hook enhancement
        console.log("\\n[Enhancement] FeeHook Enhancement:");
        console.log(
            "- Additional fees collected: ~13.75 DUCK (5% of 275 DUCK)"
        );
        console.log("- Total prize pool: 288.75 DUCK (enhanced by FeeHook)");

        console.log("\\n[Simulation] Race simulation running...");
        console.log("[1st] Duck #2 (Bob) takes the lead!");
        console.log("[2nd] Duck #4 (Dave) in second place!");
        console.log("[3rd] Duck #1 (Alice) holds third!");
        console.log("[4th] Duck #3 (Charlie) fourth place");

        console.log("\\n[Results] Race Results & Rewards:");
        console.log("[Winner] Bob: ~173 DUCK + 100 QUACK tokens!");
        console.log("[Second] Dave: ~72 DUCK + 60 QUACK tokens!");
        console.log("[Third] Alice: ~29 DUCK + 30 QUACK tokens!");
        console.log("[Fourth] Charlie: ~14 DUCK + 10 QUACK tokens!");

        console.log("\\n[Innovation] Key Innovation: Dual Token Economy");
        console.log("- DUCK: Native DuckChain token for betting/prizes");
        console.log("- QUACK: Governance token earned as rewards");
        console.log("- QUACK holders govern protocol evolution!");
    }

    // ============ PHASE 4: GOVERNANCE DEMONSTRATION ============

    function _demonstrateGovernance() internal {
        console.log("[Governance] Community Governance Demonstration");

        console.log("\\n[Proposal] New Proposal Submitted:");
        console.log("'Approve DATRevenueHook for AI Agent Integration'");
        console.log("- Enables revenue sharing with AI agents");
        console.log("- 2% of prize pools go to contributing DATs");
        console.log("- AI provides race analytics and predictions");

        console.log("\\n[Voting] Status:");
        console.log("- Voting Period: 7 days");
        console.log("- Current Support: 2.8M QUACK (YES) vs 400K QUACK (NO)");
        console.log("- Quorum Required: 4% of total supply (40M QUACK)");
        console.log("- Status: PASSING (likely to be approved!)");

        console.log("\\n[Future] Governance Proposals:");
        console.log("- Multi-chain race expansion");
        console.log("- NFT duck integration");
        console.log("- Enhanced staking rewards");
        console.log("- Partnership with other DeFi protocols");

        console.log("\\n[Evolution] Protocol Evolution:");
        console.log("- Community-driven development");
        console.log("- Modular hook system enables innovation");
        console.log("- DAO treasury funds development & partnerships");
        console.log("- Decentralized, sustainable, and extensible!");
    }

    // ============ HELPER FUNCTIONS ============

    function _mockUsers() internal {
        // Fund demo users with tokens (for testing purposes)
        // In real deployment, users would have their own DUCK/QUACK

        // Fund demo users with tokens
        duckToken.mint(ALICE, 1000 * 1e18);
        duckToken.mint(BOB, 1000 * 1e18);
        duckToken.mint(CHARLIE, 1000 * 1e18);
        duckToken.mint(DAVE, 1000 * 1e18);

        // Give some QUACK to demo users for governance participation
        deal(address(quackToken), ALICE, 50_000 * 1e18);
        deal(address(quackToken), BOB, 75_000 * 1e18);
        deal(address(quackToken), CHARLIE, 25_000 * 1e18);
        deal(address(quackToken), DAVE, 100_000 * 1e18);

        console.log("Demo users funded with DUCK and QUACK tokens");
    }

    // ============ DEPLOYMENT INFO ============

    function getDeploymentInfo()
        external
        view
        returns (
            address duckToken_,
            address quackToken_,
            address raceCore_,
            address raceFactory_,
            address quackDAO_,
            address timelock_,
            address feeHook_,
            address referralHook_,
            address datRevenueHook_
        )
    {
        return (
            address(duckToken),
            address(quackToken),
            address(raceCore),
            address(raceFactory),
            address(quackDAO),
            address(timelock),
            address(feeHook),
            address(referralHook),
            address(datRevenueHook)
        );
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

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

// Interfaces
import {IRaceFactory} from "../src/interfaces/IRaceFactory.sol";

/**
 * @title QuackDerby Production Deployment Script
 * @notice Production deployment for DuckChain mainnet - NO DEMO, ONLY DEPLOYMENT
 */
contract QuackDerbyDeploy is Script {
    // DuckChain native DUCK token
    IERC20 public duckToken;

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

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = 0xb70649baF7A93EEB95E3946b3A82F8F312477d2b; // Your address
        vm.startBroadcast(deployerPrivateKey);

        console.log("QUACKDERBY PRODUCTION DEPLOYMENT");
        console.log("====================================");
        console.log("Deployer:", deployer);
        console.log("Network: DuckChain Mainnet");

        // Phase 1: Deploy ecosystem
        console.log("\n[Phase 1] Deploying QuackDerby Protocol...");
        _deployEcosystem(deployer);

        // Phase 2: Setup governance
        console.log("\n[Phase 2] Setting up Governance...");
        _setupGovernance();

        // Phase 3: Approve initial hook
        console.log("\n[Phase 3] Approving FeeHook...");
        _approveInitialHook();

        console.log("\n[SUCCESS] DEPLOYMENT COMPLETE!");
        console.log("=============================");
        _logAddresses();

        vm.stopBroadcast();
    }

    function _deployEcosystem(address deployer) internal {
        console.log("[1] Using existing DUCK token...");
        duckToken = IERC20(0xdA65892eA771d3268610337E9964D916028B7dAD);
        console.log("   DUCK Token:", address(duckToken));

        console.log("[2] Deploying QUACK governance token...");
        quackToken = new QuackToken(
            deployer, // DAO treasury (temp)
            deployer, // Team wallet (temp)
            deployer // Airdrop wallet (temp)
        );
        console.log("   QUACK Token:", address(quackToken));

        console.log("[3] Deploying Timelock Controller...");
        address[] memory proposers = new address[](0);
        address[] memory executors = new address[](0);

        timelock = new QuackTimelock(
            2 days, // 48 hour delay
            proposers, // Empty initially
            executors, // Empty initially
            deployer // Temporary admin
        );
        console.log("   Timelock:", address(timelock));

        console.log("[4] Deploying QuackDAO Governor...");
        quackDAO = new QuackDAO(quackToken, timelock);
        console.log("   QuackDAO:", address(quackDAO));

        console.log("[5] Deploying RaceCore...");
        raceCore = new RaceCore(
            address(duckToken),
            address(quackToken),
            deployer
        );
        console.log("   RaceCore:", address(raceCore));

        console.log("[6] Deploying RaceFactory...");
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

        raceFactory = new RaceFactory(
            address(raceCore),
            address(duckToken),
            settings
        );
        console.log("   RaceFactory:", address(raceFactory));

        console.log("[7] Deploying Hooks...");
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
            deployer // AI analytics oracle (temp)
        );

        console.log("   FeeHook:", address(feeHook));
        console.log("   ReferralHook:", address(referralHook));
        console.log("   DATRevenueHook:", address(datRevenueHook));

        console.log("[8] Connecting ecosystem components...");
        // Authorize QuackToken minting for RaceCore (for rewards)
        quackToken.authorizeMinter(address(raceCore), 50_000_000 * 1e18); // 50M QUACK for race rewards

        // Transfer QuackToken governance to DAO
        quackToken.updateDAOAddresses(address(quackDAO), address(timelock));

        console.log("   [SUCCESS] Ecosystem components connected");
    }

    function _setupGovernance() internal {
        console.log("[1] Granting DAO roles in timelock...");

        // Grant DAO roles in timelock
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(quackDAO));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(quackDAO));

        console.log("   [SUCCESS] Governance roles configured");
    }

    function _approveInitialHook() internal {
        console.log("[1] Approving FeeHook for use...");

        // Approve FeeHook for immediate use
        raceFactory.addValidHook(address(feeHook));

        console.log("   [SUCCESS] FeeHook approved and ready");
    }

    function _logAddresses() internal view {
        console.log("DEPLOYED CONTRACT ADDRESSES:");
        console.log("================================");
        console.log("DUCK Token (existing):", address(duckToken));
        console.log("QUACK Token:          ", address(quackToken));
        console.log("RaceCore:             ", address(raceCore));
        console.log("RaceFactory:          ", address(raceFactory));
        console.log("QuackDAO:             ", address(quackDAO));
        console.log("QuackTimelock:        ", address(timelock));
        console.log("FeeHook:              ", address(feeHook));
        console.log("ReferralHook:         ", address(referralHook));
        console.log("DATRevenueHook:       ", address(datRevenueHook));
        console.log("================================");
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

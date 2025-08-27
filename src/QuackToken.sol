// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title QuackToken (QUACK)
 * @notice Governance and rewards token for QuackDerby ecosystem
 * @dev ERC20 with governance capabilities and controlled minting for rewards
 *
 * Key Features:
 * - Governance voting power (OpenZeppelin Governor compatible)
 * - Controlled minting for race rewards and ecosystem incentives
 * - Staking system with voting power multipliers
 * - DAO treasury management integration
 * - Burn mechanisms for deflationary tokenomics
 *
 * Token Distribution:
 * - 40% Race Rewards (minted over time)
 * - 25% DAO Treasury
 * - 20% Team (4 year vesting)
 * - 10% Early Adopters/Airdrop
 * - 5% Liquidity/Partnerships
 *
 * Governance Use Cases:
 * - Approve new hook contracts
 * - Modify protocol parameters
 * - Treasury management
 * - Fee structure changes
 * - New race templates
 */
contract QuackToken is
    ERC20,
    ERC20Permit,
    ERC20Votes,
    Ownable,
    ReentrancyGuard,
    Pausable
{
    // ============ CONSTANTS ============

    uint256 public constant MAX_SUPPLY = 1_000_000_000 * 1e18; // 1B QUACK
    uint256 public constant INITIAL_SUPPLY = 350_000_000 * 1e18; // 35% initial mint
    uint256 public constant REWARDS_ALLOCATION = 400_000_000 * 1e18; // 40% for rewards

    // Staking and governance
    uint256 public constant MIN_STAKE_DURATION = 7 days;
    uint256 public constant MAX_STAKE_DURATION = 1460 days; // 4 years
    uint256 public constant BASE_VOTING_MULTIPLIER = 10000; // 1x in basis points
    uint256 public constant MAX_VOTING_MULTIPLIER = 40000; // 4x max multiplier

    // ============ STATE VARIABLES ============

    // Authorized minters (RaceCore, DAO, etc.)
    mapping(address => bool) public authorizedMinters;
    mapping(address => uint256) public minterAllocation; // Remaining allocation per minter

    // Staking system
    struct Stake {
        uint256 amount;
        uint256 startTime;
        uint256 duration;
        uint256 votingPower;
        bool active;
    }

    mapping(address => mapping(uint256 => Stake)) public stakes;
    mapping(address => uint256) public stakeCount;
    mapping(address => uint256) public totalStaked;
    mapping(address => uint256) public totalVotingPower;

    // Rewards tracking
    uint256 public totalRewardsMinted;
    uint256 public remainingRewardsAllocation;

    // DAO integration
    address public daoGovernor;
    address public daoTreasury;

    // Burn tracking for deflationary mechanism
    uint256 public totalBurned;
    mapping(string => uint256) public burnReasons; // reason => amount burned

    // ============ EVENTS ============

    event MinterAuthorized(address indexed minter, uint256 allocation);
    event MinterDeauthorized(address indexed minter);
    event TokensStaked(
        address indexed staker,
        uint256 indexed stakeId,
        uint256 amount,
        uint256 duration,
        uint256 votingPower
    );
    event TokensUnstaked(
        address indexed staker,
        uint256 indexed stakeId,
        uint256 amount
    );
    event TokensBurned(address indexed from, uint256 amount, string reason);
    event RewardsMinted(address indexed to, uint256 amount, string reason);
    event DAOAddressesUpdated(address governor, address treasury);

    // ============ CONSTRUCTOR ============

    constructor(
        address _daoTreasury,
        address _teamWallet,
        address _airdropWallet
    )
        ERC20("QuackToken", "QUACK")
        ERC20Permit("QuackToken")
        Ownable(msg.sender)
    {
        require(_daoTreasury != address(0), "QuackToken: Invalid DAO treasury");
        require(_teamWallet != address(0), "QuackToken: Invalid team wallet");
        require(
            _airdropWallet != address(0),
            "QuackToken: Invalid airdrop wallet"
        );

        daoTreasury = _daoTreasury;
        remainingRewardsAllocation = REWARDS_ALLOCATION;

        // Initial token distribution
        _mint(_daoTreasury, 250_000_000 * 1e18); // 25% DAO Treasury
        _mint(_teamWallet, 200_000_000 * 1e18); // 20% Team (add vesting externally)
        _mint(_airdropWallet, 100_000_000 * 1e18); // 10% Airdrop/Early Adopters
        _mint(msg.sender, 50_000_000 * 1e18); // 5% Deployer (for partnerships/liquidity)

        // The remaining 40% (400M) is allocated for rewards over time
    }

    // ============ MINTING & REWARDS ============

    /**
     * @notice Mint rewards to users (authorized minters only)
     * @param to Recipient address
     * @param amount Amount to mint
     * @param reason Reason for minting (for transparency)
     */
    function mintRewards(
        address to,
        uint256 amount,
        string calldata reason
    ) external {
        require(
            authorizedMinters[msg.sender],
            "QuackToken: Not authorized minter"
        );
        require(
            amount <= minterAllocation[msg.sender],
            "QuackToken: Exceeds allocation"
        );
        require(
            totalRewardsMinted + amount <= REWARDS_ALLOCATION,
            "QuackToken: Exceeds rewards allocation"
        );
        require(
            totalSupply() + amount <= MAX_SUPPLY,
            "QuackToken: Exceeds max supply"
        );

        minterAllocation[msg.sender] -= amount;
        totalRewardsMinted += amount;
        remainingRewardsAllocation -= amount;

        _mint(to, amount);
        emit RewardsMinted(to, amount, reason);
    }

    /**
     * @notice Authorize a contract to mint rewards
     * @param minter Address to authorize
     * @param allocation Maximum tokens this minter can mint
     */
    function authorizeMinter(
        address minter,
        uint256 allocation
    ) external onlyOwner {
        require(minter != address(0), "QuackToken: Invalid minter");
        require(
            allocation <= remainingRewardsAllocation,
            "QuackToken: Exceeds available allocation"
        );

        if (!authorizedMinters[minter]) {
            authorizedMinters[minter] = true;
            minterAllocation[minter] = allocation;
            remainingRewardsAllocation -= allocation;

            emit MinterAuthorized(minter, allocation);
        }
    }

    /**
     * @notice Deauthorize a minter and return unused allocation
     * @param minter Address to deauthorize
     */
    function deauthorizeMinter(address minter) external onlyOwner {
        require(authorizedMinters[minter], "QuackToken: Not authorized");

        uint256 unusedAllocation = minterAllocation[minter];
        authorizedMinters[minter] = false;
        minterAllocation[minter] = 0;
        remainingRewardsAllocation += unusedAllocation;

        emit MinterDeauthorized(minter);
    }

    // ============ STAKING & GOVERNANCE ============

    /**
     * @notice Stake tokens for enhanced voting power
     * @param amount Amount to stake
     * @param duration Staking duration in seconds
     * @return stakeId The ID of the created stake
     */
    function stake(
        uint256 amount,
        uint256 duration
    ) external nonReentrant whenNotPaused returns (uint256 stakeId) {
        require(amount > 0, "QuackToken: Cannot stake zero");
        require(
            duration >= MIN_STAKE_DURATION,
            "QuackToken: Duration too short"
        );
        require(
            duration <= MAX_STAKE_DURATION,
            "QuackToken: Duration too long"
        );
        require(
            balanceOf(msg.sender) >= amount,
            "QuackToken: Insufficient balance"
        );

        stakeId = stakeCount[msg.sender]++;

        // Calculate voting power with time multiplier
        uint256 votingPower = _calculateVotingPower(amount, duration);

        stakes[msg.sender][stakeId] = Stake({
            amount: amount,
            startTime: block.timestamp,
            duration: duration,
            votingPower: votingPower,
            active: true
        });

        // Update totals
        totalStaked[msg.sender] += amount;
        totalVotingPower[msg.sender] += votingPower;

        // Transfer tokens to contract
        _transfer(msg.sender, address(this), amount);

        // Delegate voting power to staker (for governance)
        _delegate(msg.sender, msg.sender);

        emit TokensStaked(msg.sender, stakeId, amount, duration, votingPower);
    }

    /**
     * @notice Unstake tokens after duration expires
     * @param stakeId The stake ID to unstake
     */
    function unstake(uint256 stakeId) external nonReentrant {
        Stake storage stakeInfo = stakes[msg.sender][stakeId];
        require(stakeInfo.active, "QuackToken: Stake not active");
        require(
            block.timestamp >= stakeInfo.startTime + stakeInfo.duration,
            "QuackToken: Stake not expired"
        );

        uint256 amount = stakeInfo.amount;
        uint256 votingPower = stakeInfo.votingPower;

        // Update state
        stakeInfo.active = false;
        totalStaked[msg.sender] -= amount;
        totalVotingPower[msg.sender] -= votingPower;

        // Return staked tokens
        _transfer(address(this), msg.sender, amount);

        emit TokensUnstaked(msg.sender, stakeId, amount);
    }

    // ============ BURN MECHANISMS ============

    /**
     * @notice Burn tokens for deflationary pressure (public function)
     * @param amount Amount to burn
     * @param reason Reason for burning
     */
    function burn(uint256 amount, string calldata reason) external {
        require(
            balanceOf(msg.sender) >= amount,
            "QuackToken: Insufficient balance"
        );

        _burn(msg.sender, amount);
        totalBurned += amount;
        burnReasons[reason] += amount;

        emit TokensBurned(msg.sender, amount, reason);
    }

    /**
     * @notice Burn from specific address (authorized minters can burn rewards)
     * @param from Address to burn from
     * @param amount Amount to burn
     * @param reason Reason for burning
     */
    function burnFrom(
        address from,
        uint256 amount,
        string calldata reason
    ) external {
        require(authorizedMinters[msg.sender], "QuackToken: Not authorized");
        require(balanceOf(from) >= amount, "QuackToken: Insufficient balance");

        _spendAllowance(from, msg.sender, amount);
        _burn(from, amount);
        totalBurned += amount;
        burnReasons[reason] += amount;

        emit TokensBurned(from, amount, reason);
    }

    // ============ VIEW FUNCTIONS ============

    function getStakeInfo(
        address staker,
        uint256 stakeId
    ) external view returns (Stake memory) {
        return stakes[staker][stakeId];
    }

    function getVotingPower(address account) external view returns (uint256) {
        return totalVotingPower[account];
    }

    function calculateVotingPower(
        uint256 amount,
        uint256 duration
    ) external pure returns (uint256) {
        return _calculateVotingPower(amount, duration);
    }

    function getRemainingRewardsAllocation() external view returns (uint256) {
        return remainingRewardsAllocation;
    }

    function getCirculatingSupply() external view returns (uint256) {
        return
            totalSupply() - balanceOf(address(this)) - balanceOf(daoTreasury);
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @notice Calculate voting power with time-based multiplier
     * @param amount Amount staked
     * @param duration Staking duration
     * @return votingPower Calculated voting power
     */
    function _calculateVotingPower(
        uint256 amount,
        uint256 duration
    ) internal pure returns (uint256) {
        // Linear multiplier: 1x at MIN_STAKE_DURATION, 4x at MAX_STAKE_DURATION
        uint256 durationMultiplier = BASE_VOTING_MULTIPLIER +
            ((MAX_VOTING_MULTIPLIER - BASE_VOTING_MULTIPLIER) * duration) /
            MAX_STAKE_DURATION;

        return (amount * durationMultiplier) / BASE_VOTING_MULTIPLIER;
    }

    // Override required functions for ERC20Votes
    function _update(
        address from,
        address to,
        uint256 amount
    ) internal override(ERC20, ERC20Votes) {
        super._update(from, to, amount);
    }

    function nonces(
        address owner
    ) public view override(ERC20Permit, Nonces) returns (uint256) {
        return super.nonces(owner);
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Update DAO addresses (owner only)
     * @param _governor New governor address
     * @param _treasury New treasury address
     */
    function updateDAOAddresses(
        address _governor,
        address _treasury
    ) external onlyOwner {
        require(_governor != address(0), "QuackToken: Invalid governor");
        require(_treasury != address(0), "QuackToken: Invalid treasury");

        daoGovernor = _governor;
        daoTreasury = _treasury;

        emit DAOAddressesUpdated(_governor, _treasury);
    }

    /**
     * @notice Emergency pause (owner only)
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @notice Unpause (owner only)
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice Transfer ownership to DAO after deployment (one-time)
     */
    function transferToDAO() external onlyOwner {
        require(daoGovernor != address(0), "QuackToken: DAO governor not set");
        _transferOwnership(daoGovernor);
    }
}

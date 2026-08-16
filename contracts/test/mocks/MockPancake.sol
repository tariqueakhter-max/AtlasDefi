// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {Math} from "openzeppelin-contracts/contracts/utils/math/Math.sol";

import {MockERC20} from "./MockERC20.sol";

/// @notice Constant-product pair with the same reserve/LP mechanics as PancakeSwap v2.
contract MockPancakePair is ERC20 {
    using Math for uint256;

    address public immutable token0;
    address public immutable token1;

    constructor(address tokenA, address tokenB) ERC20("Mock LP", "MLP") {
        (token0, token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
    }

    function getReserves() external view returns (uint112, uint112, uint32) {
        return (
            uint112(IERC20(token0).balanceOf(address(this))),
            uint112(IERC20(token1).balanceOf(address(this))),
            uint32(block.timestamp)
        );
    }

    function mintTo(address to, uint256 amount0, uint256 amount1) external returns (uint256 liquidity) {
        uint256 supply = totalSupply();
        if (supply == 0) {
            liquidity = Math.sqrt(amount0 * amount1);
        } else {
            uint256 reserve0 = IERC20(token0).balanceOf(address(this)) - amount0;
            uint256 reserve1 = IERC20(token1).balanceOf(address(this)) - amount1;
            uint256 byToken0 = amount0.mulDiv(supply, reserve0);
            uint256 byToken1 = amount1.mulDiv(supply, reserve1);
            liquidity = byToken0 < byToken1 ? byToken0 : byToken1;
        }
        _mint(to, liquidity);
    }

    function burnFrom(address from, uint256 liquidity, address to) external returns (uint256 amount0, uint256 amount1) {
        uint256 supply = totalSupply();
        amount0 = liquidity.mulDiv(IERC20(token0).balanceOf(address(this)), supply);
        amount1 = liquidity.mulDiv(IERC20(token1).balanceOf(address(this)), supply);

        _burn(from, liquidity);
        IERC20(token0).transfer(to, amount0);
        IERC20(token1).transfer(to, amount1);
    }

    function swapOut(address tokenOut, uint256 amountOut, address to) external {
        IERC20(tokenOut).transfer(to, amountOut);
    }
}

/// @notice Router with PancakeSwap v2 pricing (0.25% fee) over a single mock pair.
contract MockPancakeRouter {
    using Math for uint256;

    MockPancakePair public immutable pair;

    error UnsupportedPath();
    error InsufficientOutput(uint256 amountOut, uint256 amountOutMin);
    error Expired();

    constructor(MockPancakePair pair_) {
        pair = pair_;
    }

    function factory() external view returns (address) {
        return address(pair);
    }

    function getAmountsOut(uint256 amountIn, address[] calldata path) external view returns (uint256[] memory) {
        uint256[] memory amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        for (uint256 i; i + 1 < path.length; ++i) {
            amounts[i + 1] = _quote(path[i], path[i + 1], amounts[i]);
        }
        return amounts;
    }

    function _quote(address tokenIn, address tokenOut, uint256 amountIn) private view returns (uint256) {
        uint256 reserveIn = IERC20(tokenIn).balanceOf(address(pair));
        uint256 reserveOut = IERC20(tokenOut).balanceOf(address(pair));
        if (reserveIn == 0 || reserveOut == 0) revert UnsupportedPath();

        uint256 amountInWithFee = amountIn * 9975;
        return (amountInWithFee * reserveOut) / (reserveIn * 10_000 + amountInWithFee);
    }

    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts) {
        if (deadline < block.timestamp) revert Expired();

        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        IERC20(path[0]).transferFrom(msg.sender, address(pair), amountIn);

        for (uint256 i; i + 1 < path.length; ++i) {
            amounts[i + 1] = _quote(path[i], path[i + 1], amounts[i]);
            address recipient = i + 2 == path.length ? to : address(pair);
            pair.swapOut(path[i + 1], amounts[i + 1], recipient);
        }

        uint256 amountOut = amounts[path.length - 1];
        if (amountOut < amountOutMin) revert InsufficientOutput(amountOut, amountOutMin);
    }

    function addLiquidity(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity) {
        if (deadline < block.timestamp) revert Expired();

        (amountA, amountB) = (amountADesired, amountBDesired);
        if (amountA < amountAMin) revert InsufficientOutput(amountA, amountAMin);
        if (amountB < amountBMin) revert InsufficientOutput(amountB, amountBMin);

        IERC20(tokenA).transferFrom(msg.sender, address(pair), amountA);
        IERC20(tokenB).transferFrom(msg.sender, address(pair), amountB);

        (uint256 amount0, uint256 amount1) = tokenA == pair.token0() ? (amountA, amountB) : (amountB, amountA);
        liquidity = pair.mintTo(to, amount0, amount1);
    }

    function removeLiquidity(
        address tokenA,
        address tokenB,
        uint256 liquidity,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB) {
        if (deadline < block.timestamp) revert Expired();

        IERC20(address(pair)).transferFrom(msg.sender, address(this), liquidity);
        (uint256 amount0, uint256 amount1) = pair.burnFrom(address(this), liquidity, to);
        (amountA, amountB) = tokenA == pair.token0() ? (amount0, amount1) : (amount1, amount0);

        if (amountA < amountAMin) revert InsufficientOutput(amountA, amountAMin);
        if (amountB < amountBMin) revert InsufficientOutput(amountB, amountBMin);
        tokenB;
    }
}

/// @notice MasterChef-v2-style farm that pays a fixed reward per claim.
contract MockMasterChef {
    struct UserInfo {
        uint256 amount;
        uint256 rewardDebt;
    }

    address public immutable lp;
    MockERC20 public immutable reward;
    mapping(uint256 pid => mapping(address user => UserInfo info)) private _users;
    mapping(address user => uint256 amount) public pending;

    constructor(address lp_, MockERC20 reward_) {
        lp = lp_;
        reward = reward_;
    }

    function lpToken(uint256) external view returns (address) {
        return lp;
    }

    function userInfo(uint256 pid, address user) external view returns (uint256, uint256) {
        UserInfo memory info = _users[pid][user];
        return (info.amount, info.rewardDebt);
    }

    function pendingCake(uint256, address user) external view returns (uint256) {
        return pending[user];
    }

    function setPending(address user, uint256 amount) external {
        pending[user] = amount;
    }

    function deposit(uint256 pid, uint256 amount) external {
        _claim(msg.sender);
        if (amount > 0) {
            IERC20(lp).transferFrom(msg.sender, address(this), amount);
            _users[pid][msg.sender].amount += amount;
        }
    }

    function withdraw(uint256 pid, uint256 amount) external {
        _claim(msg.sender);
        if (amount > 0) {
            _users[pid][msg.sender].amount -= amount;
            IERC20(lp).transfer(msg.sender, amount);
        }
    }

    function _claim(address user) private {
        uint256 amount = pending[user];
        if (amount == 0) return;
        pending[user] = 0;
        reward.mint(user, amount);
    }
}

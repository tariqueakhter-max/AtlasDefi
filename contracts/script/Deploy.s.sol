// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol";

import {AtlasVault} from "../src/AtlasVault.sol";
import {VenusSupplyAdapter} from "../src/adapters/VenusSupplyAdapter.sol";
import {IVToken} from "../src/interfaces/IVToken.sol";

/// @notice Deploys one AtlasDefi vault plus its Venus supply adapter.
/// @dev Testnet-only shape: `ADMIN_ADDRESS` receives admin, strategist and guardian roles, and is
///      also the profit-fee recipient. Before mainnet, admin must move to a timelock owned by a
///      multisig and the guardian must be a separate hot key. See `docs/DEPLOYMENT.md`.
///
///      The vault asset is read from the Venus market itself (`vToken.underlying()`), so a wrong
///      market address can never be paired with the wrong stablecoin.
///
///      Usage:
///        forge script script/Deploy.s.sol:Deploy --rpc-url $BSC_TESTNET_RPC_URL --broadcast
contract Deploy is Script {
    /// @dev PancakeSwap v2 router, kept here for the LP adapter deployment documented in the README.
    address internal constant PANCAKE_ROUTER_MAINNET = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address internal constant PANCAKE_ROUTER_TESTNET = 0xD99D1c33F9fC3444f8101754aBC46c52416550D1;

    struct Params {
        address admin;
        address feeRecipient;
        address vToken;
        uint256 profitFeeBps;
        uint256 depositCap;
        uint256 maxDepositPerTx;
        uint16 venusMaxAllocationBps;
        string riskProfile;
    }

    function run() external returns (AtlasVault vault, VenusSupplyAdapter venusAdapter) {
        Params memory params = _params();

        address asset = IVToken(params.vToken).underlying();
        string memory symbol = IERC20Metadata(asset).symbol();
        uint8 decimals = IERC20Metadata(asset).decimals();

        vm.startBroadcast();

        vault = new AtlasVault(
            IERC20(asset),
            string.concat("AtlasDefi ", _titleCase(params.riskProfile), " ", symbol),
            string.concat("atlas", _upperInitial(params.riskProfile), symbol),
            params.riskProfile,
            params.admin,
            params.feeRecipient,
            params.profitFeeBps,
            params.depositCap * 10 ** decimals,
            params.maxDepositPerTx * 10 ** decimals
        );

        venusAdapter = new VenusSupplyAdapter(asset, address(vault), params.vToken);

        // Roles and whitelisting must be sent by the admin, which is the broadcasting key on testnet.
        vault.grantRole(vault.STRATEGIST_ROLE(), params.admin);
        vault.grantRole(vault.GUARDIAN_ROLE(), params.admin);
        vault.setAdapter(address(venusAdapter), true, params.venusMaxAllocationBps, type(uint256).max);

        vm.stopBroadcast();

        console2.log("chain id           ", block.chainid);
        console2.log("asset              ", asset);
        console2.log("AtlasVault         ", address(vault));
        console2.log("VenusSupplyAdapter ", address(venusAdapter));
        console2.log("admin / strategist / guardian", params.admin);
        console2.log("fee recipient      ", params.feeRecipient);
        console2.log("profit fee bps     ", params.profitFeeBps);
    }

    function _params() internal view returns (Params memory params) {
        params.admin = vm.envAddress("ADMIN_ADDRESS");
        params.feeRecipient = vm.envOr("FEE_RECIPIENT", params.admin);
        params.vToken = vm.envAddress("VENUS_VTOKEN");
        params.profitFeeBps = vm.envOr("PROFIT_FEE_BPS", uint256(1_000));
        // Caps are whole units of the asset, e.g. 250000 = 250k USDT.
        params.depositCap = vm.envOr("DEPOSIT_CAP", uint256(250_000));
        params.maxDepositPerTx = vm.envOr("MAX_DEPOSIT_PER_TX", uint256(25_000));
        params.venusMaxAllocationBps = uint16(vm.envOr("VENUS_MAX_ALLOCATION_BPS", uint256(8_000)));
        params.riskProfile = vm.envOr("RISK_PROFILE", string("guard"));
    }

    function _titleCase(string memory value) private pure returns (string memory) {
        bytes memory raw = bytes(value);
        if (raw.length == 0) return value;
        if (raw[0] >= 0x61 && raw[0] <= 0x7A) raw[0] = bytes1(uint8(raw[0]) - 32);
        return string(raw);
    }

    function _upperInitial(string memory value) private pure returns (string memory) {
        bytes memory raw = bytes(value);
        if (raw.length == 0) return "";
        bytes memory initial = new bytes(1);
        initial[0] = raw[0] >= 0x61 && raw[0] <= 0x7A ? bytes1(uint8(raw[0]) - 32) : raw[0];
        return string(initial);
    }
}

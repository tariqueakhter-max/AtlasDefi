// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";

import {AtlasVault} from "../src/AtlasVault.sol";
import {PancakeV2LPAdapter} from "../src/adapters/PancakeV2LPAdapter.sol";

/// @notice Deploys a PancakeSwap v2 stable-LP adapter and whitelists it on an existing vault.
/// @dev Only for pools of two correlated stables (e.g. USDT/USDC). The adapter's own constructor
///      re-checks that the pair really contains the vault asset and the declared pair token, and
///      that the farm pid points at that exact LP token.
contract AddPancakeAdapter is Script {
    function run() external returns (PancakeV2LPAdapter adapter) {
        AtlasVault vault = AtlasVault(vm.envAddress("VAULT_ADDRESS"));
        bool farmEnabled = vm.envOr("PANCAKE_FARM_ENABLED", false);

        address[] memory rewardPath;
        if (farmEnabled) {
            // e.g. CAKE,WBNB,USDT
            rewardPath = vm.envAddress("PANCAKE_REWARD_PATH", ",");
        }

        PancakeV2LPAdapter.Config memory config = PancakeV2LPAdapter.Config({
            asset: vault.asset(),
            vault: address(vault),
            router: vm.envAddress("PANCAKE_ROUTER"),
            pair: vm.envAddress("PANCAKE_PAIR"),
            pairToken: vm.envAddress("PANCAKE_PAIR_TOKEN"),
            masterChef: farmEnabled ? vm.envAddress("PANCAKE_MASTERCHEF") : address(0),
            rewardToken: farmEnabled ? vm.envAddress("PANCAKE_REWARD_TOKEN") : address(0),
            farmPid: vm.envOr("PANCAKE_FARM_PID", uint256(0)),
            farmEnabled: farmEnabled,
            slippageBps: vm.envOr("PANCAKE_SLIPPAGE_BPS", uint256(50)),
            rewardPath: rewardPath
        });

        uint16 maxAllocationBps = uint16(vm.envOr("PANCAKE_MAX_ALLOCATION_BPS", uint256(3_000)));

        vm.startBroadcast();
        adapter = new PancakeV2LPAdapter(config);
        vault.setAdapter(address(adapter), true, maxAllocationBps, type(uint256).max);
        vm.stopBroadcast();

        console2.log("PancakeV2LPAdapter ", address(adapter));
        console2.log("max allocation bps ", maxAllocationBps);
    }
}

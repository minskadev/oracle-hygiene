import type { Address } from 'viem'

export const ABI_GETTER_FUNCTIONS = [
	'priceFeed',
	'oracle',
	'feed',
	'aggregator',
	'chainlinkFeed',
	'getPriceFeed',
] as const

export type AbiGetterFunction = (typeof ABI_GETTER_FUNCTIONS)[number]
export type ProtocolAdapterName = 'demo'
export type AdapterType = 'static' | 'abi-getter' | 'protocol'

export type StaticAdapterConfig = {
	type: 'static'
	feeds: string[]
}

export type AbiGetterAdapterConfig = {
	type: 'abi-getter'
}

export type ProtocolAdapterConfig = {
	type: 'protocol'
	name: ProtocolAdapterName
}

export type AdapterConfig = StaticAdapterConfig | AbiGetterAdapterConfig | ProtocolAdapterConfig

export type ChainReference = number | string

export type TargetConfig = {
	chainId: ChainReference
	protocolAddress: string
	label?: string
	adapter: AdapterConfig
}

export type ScanConfig = {
	targets: TargetConfig[]
}

export type DiscoveredFeed = {
	targetIndex: number
	chainId: ChainReference
	protocolAddress: Address
	feedAddress: Address
	label?: string
	adapterType?: AdapterType
}

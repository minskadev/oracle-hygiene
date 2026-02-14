import type { Abi, Address } from 'viem'

export type DiscoveryContext = {
	chainSelector: string
	label?: string
}

export type DiscoveryReadParams = {
	address: Address
	abi: Abi
	functionName: string
	args?: readonly unknown[]
}

export type DiscoveryReadClient = {
	readContract: (params: DiscoveryReadParams) => Promise<unknown> | unknown
}

export interface ProtocolDiscoveryAdapter {
	discover(
		client: DiscoveryReadClient | undefined,
		protocolAddress: Address,
		context: DiscoveryContext,
	): Promise<Address[]>
}

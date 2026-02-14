import { getAddress, isAddress, type Abi, type Address } from 'viem'
import type { DiscoveryContext, DiscoveryReadClient, ProtocolDiscoveryAdapter } from './types'

type LogFn = (message: string) => void

const ADAPTER_NAME = 'protocol:demo'
export const DEFAULT_DEMO_PROTOCOL_MAX_FEEDS = 20

type AdapterDeps = {
	log: LogFn
	debug?: LogFn
	maxFeeds?: number
}

const feedCountAbis: { abi: Abi; functionName: string }[] = [
	{
		abi: [
			{
				type: 'function',
				name: 'getFeedCount',
				stateMutability: 'view',
				inputs: [],
				outputs: [{ name: '', type: 'uint256' }],
			},
		],
		functionName: 'getFeedCount',
	},
	{
		abi: [
			{
				type: 'function',
				name: 'feedCount',
				stateMutability: 'view',
				inputs: [],
				outputs: [{ name: '', type: 'uint256' }],
			},
		],
		functionName: 'feedCount',
	},
]

const feedByIndexAbis: { abi: Abi; functionName: string }[] = [
	{
		abi: [
			{
				type: 'function',
				name: 'getFeedAtIndex',
				stateMutability: 'view',
				inputs: [{ name: 'index', type: 'uint256' }],
				outputs: [{ name: '', type: 'address' }],
			},
		],
		functionName: 'getFeedAtIndex',
	},
	{
		abi: [
			{
				type: 'function',
				name: 'feeds',
				stateMutability: 'view',
				inputs: [{ name: 'index', type: 'uint256' }],
				outputs: [{ name: '', type: 'address' }],
			},
		],
		functionName: 'feeds',
	},
]

const toErrorMessage = (error: unknown): string => {
	if (error instanceof Error && error.message.length > 0) {
		return error.message
	}

	return String(error)
}

const toNonNegativeInteger = (value: unknown): number | undefined => {
	if (typeof value === 'number' && Number.isInteger(value) && value >= 0) {
		return value
	}

	if (typeof value === 'bigint' && value >= 0n) {
		return Number(value)
	}

	if (typeof value === 'string' && /^\d+$/.test(value)) {
		return Number(value)
	}

	return undefined
}

const toNormalizedAddress = (value: unknown): Address | undefined => {
	return typeof value === 'string' && isAddress(value) ? getAddress(value) : undefined
}

const readFeedCount = async (
	client: DiscoveryReadClient,
	protocolAddress: Address,
	debug: LogFn,
): Promise<number | undefined> => {
	for (const { abi, functionName } of feedCountAbis) {
		try {
			debug(
				`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}() attempt`,
			)
			const value = await Promise.resolve(
				client.readContract({
					address: protocolAddress,
					abi,
					functionName,
				}),
			)
			const parsed = toNonNegativeInteger(value)
			if (parsed === undefined) {
				debug(
					`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}() skippedInvalid=${String(value)}`,
				)
				continue
			}

			return parsed
		} catch (error) {
			debug(
				`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}() failed=${toErrorMessage(error)}`,
			)
		}
	}

	return undefined
}

const readFeedAtIndex = async (
	client: DiscoveryReadClient,
	protocolAddress: Address,
	index: number,
	debug: LogFn,
): Promise<Address | undefined> => {
	for (const { abi, functionName } of feedByIndexAbis) {
		try {
			debug(
				`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}(${index}) attempt`,
			)
			const value = await Promise.resolve(
				client.readContract({
					address: protocolAddress,
					abi,
					functionName,
					args: [BigInt(index)],
				}),
			)
			const parsed = toNormalizedAddress(value)
			if (!parsed) {
				debug(
					`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}(${index}) skippedInvalid=${String(value)}`,
				)
				continue
			}

			return parsed
		} catch (error) {
			debug(
				`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${functionName}(${index}) failed=${toErrorMessage(error)}`,
			)
		}
	}

	return undefined
}

export const createDemoProtocolAdapter = (deps: AdapterDeps): ProtocolDiscoveryAdapter => {
	const debug = deps.debug ?? (() => {})
	const maxFeeds = deps.maxFeeds ?? DEFAULT_DEMO_PROTOCOL_MAX_FEEDS

	return {
		discover: async (
			client: DiscoveryReadClient | undefined,
			protocolAddress: Address,
			context: DiscoveryContext,
		): Promise<Address[]> => {
			if (!client) {
				deps.log(
					`discoveryAdapter summary adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} candidates=0 reason=missingClient`,
				)
				return []
			}

			const count = await readFeedCount(client, protocolAddress, debug)
			if (count === undefined) {
				deps.log(
					`discoveryAdapter summary adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} candidates=0 reason=feedCountUnavailable`,
				)
				return []
			}

			const candidates: Address[] = []
			const seen = new Set<string>()
			const upperBound = Math.min(count, maxFeeds)

			for (let index = 0; index < upperBound; index += 1) {
				const candidate = await readFeedAtIndex(client, protocolAddress, index, debug)
				if (!candidate) {
					continue
				}

				const key = candidate.toLowerCase()
				if (seen.has(key)) {
					continue
				}

				seen.add(key)
				candidates.push(candidate)
			}

			deps.log(
				`discoveryAdapter summary adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} candidates=${candidates.length}`,
			)
			return candidates
		},
	}
}

import { getAddress, isAddress, type Abi, type Address } from 'viem'
import type { DiscoveryContext, DiscoveryReadClient, ProtocolDiscoveryAdapter } from './types'

type LogFn = (message: string) => void

const ADAPTER_NAME = 'abi-getter'
export const DEFAULT_ABI_GETTER_MAX_FEEDS = 20

const GETTER_FUNCTIONS = [
	'priceFeed',
	'oracle',
	'feed',
	'aggregator',
	'chainlinkFeed',
	'getPriceFeed',
] as const

type GetterFunction = (typeof GETTER_FUNCTIONS)[number]

type AdapterDeps = {
	log: LogFn
	debug?: LogFn
	maxFeeds?: number
}

const getterAbi = (getterName: GetterFunction): Abi => [
	{
		type: 'function',
		name: getterName,
		stateMutability: 'view',
		inputs: [],
		outputs: [{ name: '', type: 'address' }],
	},
]

const feedCountAbi: Abi = [
	{
		type: 'function',
		name: 'feedCount',
		stateMutability: 'view',
		inputs: [],
		outputs: [{ name: '', type: 'uint256' }],
	},
]

const feedsByIndexAbi: Abi = [
	{
		type: 'function',
		name: 'feeds',
		stateMutability: 'view',
		inputs: [{ name: 'index', type: 'uint256' }],
		outputs: [{ name: '', type: 'address' }],
	},
]

const toErrorMessage = (error: unknown): string => {
	if (error instanceof Error && error.message.length > 0) {
		return error.message
	}

	return String(error)
}

const toNormalizedAddress = (value: unknown): Address | undefined => {
	return typeof value === 'string' && isAddress(value) ? getAddress(value) : undefined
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

const buildSummary = (
	protocolAddress: Address,
	context: DiscoveryContext,
	candidates: number,
): string => {
	return `discoveryAdapter summary adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} candidates=${candidates}`
}

export const createAbiGetterAdapter = (deps: AdapterDeps): ProtocolDiscoveryAdapter => {
	const debug = deps.debug ?? (() => {})
	const maxFeeds = deps.maxFeeds ?? DEFAULT_ABI_GETTER_MAX_FEEDS

	return {
		discover: async (
			client: DiscoveryReadClient | undefined,
			protocolAddress: Address,
			context: DiscoveryContext,
		): Promise<Address[]> => {
			if (!client) {
				deps.log(`${buildSummary(protocolAddress, context, 0)} reason=missingClient`)
				return []
			}

			const candidates: Address[] = []
			const seen = new Set<string>()

			for (const getterName of GETTER_FUNCTIONS) {
				try {
					debug(
						`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${getterName}() attempt`,
					)
					const value = await Promise.resolve(
						client.readContract({
							address: protocolAddress,
							abi: getterAbi(getterName),
							functionName: getterName,
						}),
					)
					const normalized = toNormalizedAddress(value)
					if (!normalized) {
						debug(
							`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${getterName}() skippedInvalid=${String(value)}`,
						)
						continue
					}

					const key = normalized.toLowerCase()
					if (!seen.has(key)) {
						seen.add(key)
						candidates.push(normalized)
					}
					debug(
						`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${getterName}() found=${normalized}`,
					)

					// Keep chain reads predictable under CRE call limits: one
					// successful zero-arg getter is enough for demo/protocols
					// where a single canonical feed getter exists.
					break
				} catch (error) {
					debug(
						`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=${getterName}() failed=${toErrorMessage(error)}`,
					)
				}
			}

			// Keep CRE read usage low on constrained environments: if any
			// zero-arg getter already yielded feeds, skip list-style probing.
			if (candidates.length > 0) {
				deps.log(buildSummary(protocolAddress, context, candidates.length))
				return candidates
			}

			try {
				debug(
					`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feedCount() attempt`,
				)
				const countRaw = await Promise.resolve(
					client.readContract({
						address: protocolAddress,
						abi: feedCountAbi,
						functionName: 'feedCount',
					}),
				)
				const count = toNonNegativeInteger(countRaw)
				if (count === undefined) {
					debug(
						`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feedCount() skippedInvalid=${String(countRaw)}`,
					)
				} else {
					const upperBound = Math.min(count, maxFeeds)
					for (let index = 0; index < upperBound; index += 1) {
						try {
							debug(
								`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feeds(${index}) attempt`,
							)
							const value = await Promise.resolve(
								client.readContract({
									address: protocolAddress,
									abi: feedsByIndexAbi,
									functionName: 'feeds',
									args: [BigInt(index)],
								}),
							)
							const normalized = toNormalizedAddress(value)
							if (!normalized) {
								debug(
									`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feeds(${index}) skippedInvalid=${String(value)}`,
								)
								continue
							}

							const key = normalized.toLowerCase()
							if (!seen.has(key)) {
								seen.add(key)
								candidates.push(normalized)
							}
							debug(
								`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feeds(${index}) found=${normalized}`,
							)
						} catch (error) {
							debug(
								`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feeds(${index}) failed=${toErrorMessage(error)}`,
							)
						}
					}
				}
			} catch (error) {
				debug(
					`discoveryAdapter debug adapter=${ADAPTER_NAME} protocol=${protocolAddress} method=feedCount() failed=${toErrorMessage(error)}`,
				)
			}

			deps.log(buildSummary(protocolAddress, context, candidates.length))
			return candidates
		},
	}
}

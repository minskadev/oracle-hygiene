import { getAddress, isAddress, type Address } from 'viem'
import { createAbiGetterAdapter } from './discovery/adapters/abiGetterAdapter'
import { createDemoProtocolAdapter } from './discovery/adapters/demoProtocolAdapter'
import { createStaticAdapter } from './discovery/adapters/staticAdapter'
import type { DiscoveryReadClient, ProtocolDiscoveryAdapter } from './discovery/adapters/types'
import type { DiscoveredFeed, ScanConfig, TargetConfig } from './discovery/types'

type LogFn = (message: string) => void

export type ScanDeps = {
	log?: LogFn
	debugLog?: LogFn
	readClient?: DiscoveryReadClient
}

const noopLog: LogFn = () => {}

const normalizeAddress = (
	value: string,
	kind: 'protocolAddress' | 'feedAddress',
	log: LogFn,
	context: string,
): Address | undefined => {
	if (!isAddress(value)) {
		log(`scanTargets skipping invalid ${kind}: ${value} (${context})`)
		return undefined
	}

	return getAddress(value)
}

const assertNever = (value: never): never => {
	throw new Error(`Unsupported adapter config: ${JSON.stringify(value)}`)
}

const createAdapterForTarget = (
	target: TargetConfig,
	deps: ScanDeps,
	log: LogFn,
): ProtocolDiscoveryAdapter => {
	if (target.adapter.type === 'static') {
		return createStaticAdapter({
			feeds: target.adapter.feeds,
			log,
		})
	}

	if (target.adapter.type === 'abi-getter') {
		return createAbiGetterAdapter({
			log,
			debug: deps.debugLog,
		})
	}

	if (target.adapter.type === 'protocol') {
		if (target.adapter.name === 'demo') {
			return createDemoProtocolAdapter({
				log,
				debug: deps.debugLog,
			})
		}

		return assertNever(target.adapter.name)
	}

	return assertNever(target.adapter)
}

const discoverTargetFeedAddresses = async (
	target: TargetConfig,
	protocolAddress: Address,
	deps: ScanDeps,
	log: LogFn,
): Promise<Address[]> => {
	const adapter = createAdapterForTarget(target, deps, log)

	try {
		return await adapter.discover(deps.readClient, protocolAddress, {
			chainSelector: String(target.chainId),
			label: target.label,
		})
	} catch (error) {
		const message = error instanceof Error && error.message.length > 0 ? error.message : String(error)
		log(
			`scanTargets adapter discovery failed protocol=${protocolAddress} adapterType=${target.adapter.type}: ${message}`,
		)
		return []
	}
}

export const scanTargets = async (config: ScanConfig, deps: ScanDeps = {}): Promise<DiscoveredFeed[]> => {
	const log = deps.log ?? noopLog
	const discovered: DiscoveredFeed[] = []
	const seenPairs = new Set<string>()
	const perTargetCounts: number[] = []

	for (const [index, target] of config.targets.entries()) {
		const targetContext = `targetIndex=${index}`
		const protocolAddress = normalizeAddress(
			target.protocolAddress,
			'protocolAddress',
			log,
			targetContext,
		)

		if (!protocolAddress) {
			perTargetCounts.push(0)
			continue
		}

		const candidateFeeds = await discoverTargetFeedAddresses(target, protocolAddress, deps, log)
		let targetDiscovered = 0

		for (const feedCandidate of candidateFeeds) {
			const feedAddress = normalizeAddress(feedCandidate, 'feedAddress', log, targetContext)
			if (!feedAddress) {
				continue
			}

			const pairKey = `${protocolAddress.toLowerCase()}:${feedAddress.toLowerCase()}`
			if (seenPairs.has(pairKey)) {
				log(
					`scanTargets skipping duplicate pair protocol=${protocolAddress} feed=${feedAddress} (${targetContext})`,
				)
				continue
			}

			seenPairs.add(pairKey)
			discovered.push({
				targetIndex: index,
				chainId: target.chainId,
				protocolAddress,
				feedAddress,
				label: target.label,
				adapterType: target.adapter.type,
			})
			targetDiscovered += 1
		}

		perTargetCounts.push(targetDiscovered)
		log(
			`scanTargets targetIndex=${index} adapterType=${target.adapter.type} discovered=${targetDiscovered}`,
		)
	}

	log(`scanTargets summary targetCount=${config.targets.length} discoveredFeeds=${discovered.length}`)
	log(`scanTargets perTargetCountList=[${perTargetCounts.join(',')}]`)

	return discovered
}

export type { DiscoveredFeed } from './discovery/types'

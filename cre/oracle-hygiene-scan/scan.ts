import { getAddress, isAddress, type Address } from 'viem'
import { discoverStaticFeedAddresses } from './discovery/static'
import type { DiscoveredFeed, ScanConfig, TargetConfig } from './discovery/types'

type LogFn = (message: string) => void

export type ScanDeps = {
	log?: LogFn
	discoverAbiGetterFeeds?: (protocolAddress: Address) => string[]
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

const discoverTargetFeedAddresses = (
	target: TargetConfig,
	protocolAddress: Address,
	deps: ScanDeps,
	log: LogFn,
): string[] => {
	if (target.adapter.type === 'static') {
		return discoverStaticFeedAddresses(target)
	}

	if (!deps.discoverAbiGetterFeeds) {
		log(`scanTargets abi-getter unavailable for protocol=${protocolAddress}; returning []`)
		return []
	}

	try {
		return deps.discoverAbiGetterFeeds(protocolAddress)
	} catch (error) {
		const message = error instanceof Error && error.message.length > 0 ? error.message : String(error)
		log(`scanTargets abi-getter failed for protocol=${protocolAddress}: ${message}`)
		return []
	}
}

export const scanTargets = (config: ScanConfig, deps: ScanDeps = {}): DiscoveredFeed[] => {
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

		const candidateFeeds = discoverTargetFeedAddresses(target, protocolAddress, deps, log)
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

	log(
		`scanTargets summary targets=${config.targets.length} discoveredFeeds=${discovered.length} perTargetCounts=[${perTargetCounts.join(',')}]`,
	)

	return discovered
}

export type { DiscoveredFeed } from './discovery/types'

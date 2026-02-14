import { isAddress } from 'viem'
import { z } from 'zod'
import heartbeatList11155111 from '../../data/feeds/heartbeats/11155111.json'
import heartbeatList31337 from '../../data/feeds/heartbeats/31337.json'
import heartbeatList7759470850252068959 from '../../data/feeds/heartbeats/7759470850252068959.json'
import type { ChainReference } from './staticList'

const addressSchema = z.string().refine((value) => isAddress(value, { strict: false }), {
	message: 'Invalid address',
})

const heartbeatEntrySchema = z.object({
	address: addressSchema,
	heartbeatSeconds: z.number().int().positive(),
})

const heartbeatConfigSchema = z.object({
	heartbeats: z.array(heartbeatEntrySchema),
})

type HeartbeatConfig = z.infer<typeof heartbeatConfigSchema>

type ResolvedHeartbeat = {
	heartbeatSeconds: number
}

const bundledHeartbeatLists: Record<string, unknown> = {
	'11155111': heartbeatList11155111,
	'31337': heartbeatList31337,
	'7759470850252068959': heartbeatList7759470850252068959,
}

const heartbeatCache = new Map<string, HeartbeatConfig>()
const emptyHeartbeatConfig: HeartbeatConfig = { heartbeats: [] }

const normalizeChainReference = (chainReference: ChainReference): string =>
	String(chainReference).trim()

const normalizeHeartbeatConfig = (config: HeartbeatConfig): HeartbeatConfig => ({
	heartbeats: config.heartbeats.map((entry) => ({
		address: entry.address.toLowerCase(),
		heartbeatSeconds: entry.heartbeatSeconds,
	})),
})

const loadHeartbeatConfig = (chainReference: ChainReference): HeartbeatConfig => {
	const chainKey = normalizeChainReference(chainReference)
	const cached = heartbeatCache.get(chainKey)
	if (cached) {
		return cached
	}

	const bundled = bundledHeartbeatLists[chainKey]
	if (!bundled) {
		heartbeatCache.set(chainKey, emptyHeartbeatConfig)
		return emptyHeartbeatConfig
	}

	const validated = heartbeatConfigSchema.parse(bundled)
	const normalized = normalizeHeartbeatConfig(validated)
	heartbeatCache.set(chainKey, normalized)

	return normalized
}

export const resolveFeedHeartbeat = (
	chainReference: ChainReference,
	normalizedFeedAddress: string,
): ResolvedHeartbeat | null => {
	const config = loadHeartbeatConfig(chainReference)
	const match = config.heartbeats.find((entry) => entry.address === normalizedFeedAddress)
	if (!match) {
		return null
	}

	return {
		heartbeatSeconds: match.heartbeatSeconds,
	}
}

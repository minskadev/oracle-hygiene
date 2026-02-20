import { isAddress } from 'viem'
import { z } from 'zod'
import feedList11155111 from '../../data/feeds/11155111.json'
import feedList31337 from '../../data/feeds/31337.json'
import feedList7759470850252068959 from '../../data/feeds/7759470850252068959.json'

const addressSchema = z.string().refine((value) => isAddress(value, { strict: false }), {
	message: 'Invalid address',
})

const deprecatedFeedSchema = z.object({
	address: addressSchema,
	reason: z.string().min(1),
})

const recommendedFeedSchema = z.object({
	address: addressSchema,
	reason: z.string().optional(),
})

const staticFeedListSchema = z.object({
	deprecated: z.array(deprecatedFeedSchema),
	recommended: z.array(recommendedFeedSchema),
})

type StaticFeedList = z.infer<typeof staticFeedListSchema>

type ResolvedStaticStatus = {
	status: 'COMPLIANT' | 'NON_COMPLIANT'
	reason: string
}

export type ChainReference = number | string

type ResolveStaticFeedStatusOptions = {
	includeDeprecated?: boolean
	includeRecommended?: boolean
}

const bundledFeedLists: Record<string, unknown> = {
	'11155111': feedList11155111,
	'31337': feedList31337,
	'7759470850252068959': feedList7759470850252068959,
}

const statusListCache = new Map<string, StaticFeedList>()

const normalizeChainReference = (chainReference: ChainReference): string =>
	String(chainReference).trim()

const normalizeList = (list: StaticFeedList): StaticFeedList => {
	return {
		deprecated: list.deprecated.map((entry) => ({
			address: entry.address.toLowerCase(),
			reason: entry.reason,
		})),
		recommended: list.recommended.map((entry) => ({
			address: entry.address.toLowerCase(),
			reason: entry.reason,
		})),
	}
}

const emptyFeedList: StaticFeedList = { deprecated: [], recommended: [] }

const loadStaticFeedList = (chainReference: ChainReference): StaticFeedList => {
	const chainKey = normalizeChainReference(chainReference)
	const cached = statusListCache.get(chainKey)
	if (cached) {
		return cached
	}

	const bundled = bundledFeedLists[chainKey]
	if (!bundled) {
		statusListCache.set(chainKey, emptyFeedList)
		return emptyFeedList
	}

	const validated = staticFeedListSchema.parse(bundled)
	const normalized = normalizeList(validated)

	statusListCache.set(chainKey, normalized)
	return normalized
}

export const resolveStaticFeedStatus = (
	chainReference: ChainReference,
	normalizedFeedAddress: string,
	options: ResolveStaticFeedStatusOptions = {},
): ResolvedStaticStatus | null => {
	const includeDeprecated = options.includeDeprecated ?? true
	const includeRecommended = options.includeRecommended ?? true
	const feedList = loadStaticFeedList(chainReference)

	if (includeDeprecated) {
		const deprecatedMatch = feedList.deprecated.find(
			(entry) => entry.address === normalizedFeedAddress,
		)
		if (deprecatedMatch) {
			return {
				status: 'NON_COMPLIANT',
				reason: deprecatedMatch.reason,
			}
		}
	}

	if (includeRecommended) {
		const recommendedMatch = feedList.recommended.find(
			(entry) => entry.address === normalizedFeedAddress,
		)
		if (recommendedMatch) {
			return {
				status: 'COMPLIANT',
				reason: recommendedMatch.reason || 'Feed is in recommended list',
			}
		}
	}

	return null
}

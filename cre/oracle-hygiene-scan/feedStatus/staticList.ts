import { isAddress } from 'viem'
import { z } from 'zod'
import feedList31337 from '../../data/feeds/31337.json'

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

const bundledFeedLists: Record<number, unknown> = {
	31337: feedList31337,
}

const statusListCache = new Map<number, StaticFeedList>()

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

const loadStaticFeedList = (chainId: number): StaticFeedList => {
	const cached = statusListCache.get(chainId)
	if (cached) {
		return cached
	}

	const bundled = bundledFeedLists[chainId]
	if (!bundled) {
		statusListCache.set(chainId, emptyFeedList)
		return emptyFeedList
	}

	const validated = staticFeedListSchema.parse(bundled)
	const normalized = normalizeList(validated)

	statusListCache.set(chainId, normalized)
	return normalized
}

export const resolveStaticFeedStatus = (
	chainId: number,
	normalizedFeedAddress: string,
): ResolvedStaticStatus | null => {
	const feedList = loadStaticFeedList(chainId)

	const deprecatedMatch = feedList.deprecated.find((entry) => entry.address === normalizedFeedAddress)
	if (deprecatedMatch) {
		return {
			status: 'NON_COMPLIANT',
			reason: deprecatedMatch.reason,
		}
	}

	const recommendedMatch = feedList.recommended.find((entry) => entry.address === normalizedFeedAddress)
	if (recommendedMatch) {
		return {
			status: 'COMPLIANT',
			reason: recommendedMatch.reason || 'Feed is in recommended list',
		}
	}

	return null
}

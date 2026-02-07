import { isAddress } from 'viem'
import { resolveStaticFeedStatus } from './staticList'

export type FeedStatus = 'UNKNOWN' | 'COMPLIANT' | 'NON_COMPLIANT'

export type FeedStatusSource = 'static'

export type FeedStatusResult = {
	status: FeedStatus
	reason: string
	source: FeedStatusSource
}

const INVALID_FEED_ADDRESS_REASON = 'Invalid feed address'
const FEED_NOT_FOUND_REASON = 'Feed not found in status list'

export const getFeedStatus = (chainId: number, feedAddress: string): FeedStatusResult => {
	if (!isAddress(feedAddress, { strict: false })) {
		return {
			status: 'UNKNOWN',
			reason: INVALID_FEED_ADDRESS_REASON,
			source: 'static',
		}
	}

	const resolvedStatus = resolveStaticFeedStatus(chainId, feedAddress.toLowerCase())

	if (resolvedStatus) {
		return {
			...resolvedStatus,
			source: 'static',
		}
	}

	return {
		status: 'UNKNOWN',
		reason: FEED_NOT_FOUND_REASON,
		source: 'static',
	}
}

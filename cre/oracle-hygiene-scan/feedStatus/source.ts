import { isAddress } from 'viem'
import { resolveStaticFeedStatus, type ChainReference } from './staticList'

export type FeedStatus = 'UNKNOWN' | 'COMPLIANT' | 'NON_COMPLIANT'

export type FeedStatusSource = 'static'

export type FeedStatusResult = {
	status: FeedStatus
	reason: string
	source: FeedStatusSource
}

const INVALID_FEED_ADDRESS_REASON = 'Invalid feed address'
const FEED_NOT_FOUND_REASON = 'Feed not found in status list'

export const getFeedStatus = (chainReference: ChainReference, feedAddress: string): FeedStatusResult => {
	if (!isAddress(feedAddress, { strict: false })) {
		return {
			status: 'UNKNOWN',
			reason: INVALID_FEED_ADDRESS_REASON,
			source: 'static',
		}
	}

	const resolvedStatus = resolveStaticFeedStatus(chainReference, feedAddress.toLowerCase())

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

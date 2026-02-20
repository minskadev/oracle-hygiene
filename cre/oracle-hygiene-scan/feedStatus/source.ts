import { isAddress } from 'viem'
import { resolveStaticFeedStatus, type ChainReference } from './staticList'
import { resolveFeedHeartbeat } from './heartbeatList'

export type FeedStatus = 'UNKNOWN' | 'COMPLIANT' | 'NON_COMPLIANT'

export type FeedStatusSource = 'static' | 'heartbeat' | 'http_live' | 'http_demo_override'

export type FeedStatusCode =
	| 'INVALID_FEED_ADDRESS'
	| 'FEED_NOT_FOUND'
	| 'DEPRECATED_FEED'
	| 'RECOMMENDED_FEED'
	| 'HEARTBEAT_OK'
	| 'HEARTBEAT_EXCEEDED'

export type FeedFreshnessObservation = {
	updatedAtSeconds: bigint
	observedAtSeconds: bigint
}

type FeedStatusOptions = {
	freshnessObservation?: FeedFreshnessObservation
	includeDeprecatedStatic?: boolean
}

export type FeedStatusResult = {
	status: FeedStatus
	code: FeedStatusCode
	reason: string
	source: FeedStatusSource
}

const INVALID_FEED_ADDRESS_REASON = 'Invalid feed address'
const FEED_NOT_FOUND_REASON = 'Feed not found in status list'

const formatReason = (code: FeedStatusCode, detail: string): string => `${code}: ${detail}`

const toFeedAgeSeconds = (observation: FeedFreshnessObservation): bigint => {
	if (observation.observedAtSeconds <= observation.updatedAtSeconds) {
		return 0n
	}

	return observation.observedAtSeconds - observation.updatedAtSeconds
}

export const getFeedStatus = (
	chainReference: ChainReference,
	feedAddress: string,
	options: FeedStatusOptions = {},
): FeedStatusResult => {
	if (!isAddress(feedAddress, { strict: false })) {
		return {
			status: 'UNKNOWN',
			code: 'INVALID_FEED_ADDRESS',
			reason: formatReason('INVALID_FEED_ADDRESS', INVALID_FEED_ADDRESS_REASON),
			source: 'static',
		}
	}

	const normalizedFeedAddress = feedAddress.toLowerCase()
	const includeDeprecatedStatic = options.includeDeprecatedStatic ?? true
	const resolvedStatus = resolveStaticFeedStatus(chainReference, normalizedFeedAddress, {
		includeDeprecated: includeDeprecatedStatic,
		includeRecommended: true,
	})

	// Deprecated feed status remains highest-precedence to preserve existing behavior.
	if (resolvedStatus?.status === 'NON_COMPLIANT') {
		return {
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: formatReason('DEPRECATED_FEED', resolvedStatus.reason),
			source: 'static',
		}
	}

	const heartbeat = resolveFeedHeartbeat(chainReference, normalizedFeedAddress)
	const freshnessObservation = options.freshnessObservation
	if (heartbeat && freshnessObservation) {
		const ageSeconds = toFeedAgeSeconds(freshnessObservation)
		const heartbeatSeconds = BigInt(heartbeat.heartbeatSeconds)

		if (ageSeconds > heartbeatSeconds) {
			return {
				status: 'NON_COMPLIANT',
				code: 'HEARTBEAT_EXCEEDED',
				reason: formatReason(
					'HEARTBEAT_EXCEEDED',
					`ageSeconds=${ageSeconds} heartbeatSeconds=${heartbeat.heartbeatSeconds} updatedAt=${freshnessObservation.updatedAtSeconds} observedAt=${freshnessObservation.observedAtSeconds}`,
				),
				source: 'heartbeat',
			}
		}

		return {
			status: 'COMPLIANT',
			code: 'HEARTBEAT_OK',
			reason: formatReason(
				'HEARTBEAT_OK',
				`ageSeconds=${ageSeconds} heartbeatSeconds=${heartbeat.heartbeatSeconds}`,
			),
			source: 'heartbeat',
		}
	}

	if (resolvedStatus) {
		return {
			status: 'COMPLIANT',
			code: 'RECOMMENDED_FEED',
			reason: formatReason(
				'RECOMMENDED_FEED',
				resolvedStatus.reason || 'Feed is in recommended list',
			),
			source: 'static',
		}
	}

	return {
		status: 'UNKNOWN',
		code: 'FEED_NOT_FOUND',
		reason: formatReason('FEED_NOT_FOUND', FEED_NOT_FOUND_REASON),
		source: 'static',
	}
}

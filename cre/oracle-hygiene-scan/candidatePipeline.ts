import { getFeedStatus, type FeedFreshnessObservation, type FeedStatusResult } from './feedStatus/source'

export type AggregatorVerificationResult =
	| {
			ok: true
			latestRoundData: {
				updatedAt: bigint
			}
	  }
	| {
			ok: false
			reason: string
	  }

export type VerificationDecision =
	| {
			kind: 'bypassed_deprecated'
	  }
	| {
			kind: 'bypassed_config'
	  }
	| {
			kind: 'passed'
			freshnessObservation: FeedFreshnessObservation
	  }
	| {
			kind: 'degraded_call_limit'
			reason: string
	  }
	| {
			kind: 'skipped_non_feed'
			reason: string
	  }

export const isCallLimitReason = (reason: string | undefined): boolean => {
	if (!reason) {
		return false
	}

	return reason.toLowerCase().includes('calllimit')
}

export const maybeVerifyFeed = async (params: {
	shouldVerifyCandidate: boolean
	isDeprecatedByHttp: boolean
	observedAtSeconds: bigint
	verifyAggregator: () => Promise<AggregatorVerificationResult>
}): Promise<VerificationDecision> => {
	if (params.isDeprecatedByHttp) {
		return { kind: 'bypassed_deprecated' }
	}

	if (!params.shouldVerifyCandidate) {
		return { kind: 'bypassed_config' }
	}

	const verification = await params.verifyAggregator()
	if (!verification.ok) {
		if (isCallLimitReason(verification.reason)) {
			return {
				kind: 'degraded_call_limit',
				reason: verification.reason,
			}
		}

		return {
			kind: 'skipped_non_feed',
			reason: verification.reason || 'unknown',
		}
	}

	return {
		kind: 'passed',
		freshnessObservation: {
			updatedAtSeconds: verification.latestRoundData.updatedAt,
			observedAtSeconds: params.observedAtSeconds,
		},
	}
}

export const classifyByHttpThenHeartbeat = (params: {
	chainId: number | string
	feedAddress: string
	httpStatusResult: FeedStatusResult | null
	freshnessObservation?: FeedFreshnessObservation
}): FeedStatusResult => {
	return (
		params.httpStatusResult ||
		getFeedStatus(params.chainId, params.feedAddress, {
			freshnessObservation: params.freshnessObservation,
		})
	)
}

export const shouldSkipIdempotency = (params: {
	statusSource: FeedStatusResult['source']
	verificationDecision: VerificationDecision
}): boolean => {
	if (params.statusSource === 'http_demo_override') {
		return true
	}

	return params.verificationDecision.kind === 'degraded_call_limit'
}

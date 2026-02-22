import { describe, expect, test } from 'bun:test'
import {
	classifyByHttpThenHeartbeat,
	maybeVerifyFeed,
	shouldSkipIdempotency,
	type AggregatorVerificationResult,
} from './candidatePipeline'

describe('candidatePipeline', () => {
	test('bypasses verification when status is already deprecated from http', async () => {
		let called = false
		const result = await maybeVerifyFeed({
			shouldVerifyCandidate: true,
			isDeprecatedByHttp: true,
			observedAtSeconds: 1000n,
			verifyAggregator: async (): Promise<AggregatorVerificationResult> => {
				called = true
				return {
					ok: true,
					latestRoundData: {
						updatedAt: 999n,
					},
				}
			},
		})

		expect(result).toEqual({ kind: 'bypassed_deprecated' })
		expect(called).toBe(false)
	})

	test('degrades on call-limit verifier errors and skips idempotency', async () => {
		const result = await maybeVerifyFeed({
			shouldVerifyCandidate: true,
			isDeprecatedByHttp: false,
			observedAtSeconds: 1000n,
			verifyAggregator: async (): Promise<AggregatorVerificationResult> => ({
				ok: false,
				reason: 'latestRoundData failed: Error PerWorkflow.ChainRead.CallLimit limited',
			}),
		})

		expect(result).toEqual({
			kind: 'degraded_call_limit',
			reason: 'latestRoundData failed: Error PerWorkflow.ChainRead.CallLimit limited',
		})
		expect(
			shouldSkipIdempotency({
				statusSource: 'heartbeat',
				verificationDecision: result,
			}),
		).toBe(true)
	})

	test('classifies with http result before heartbeat fallback', () => {
		const statusResult = classifyByHttpThenHeartbeat({
			chainId: 11155111,
			feedAddress: '0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43',
			httpStatusResult: {
				status: 'NON_COMPLIANT',
				code: 'DEPRECATED_FEED',
				reason: 'DEPRECATED_FEED: demo fixture',
				source: 'http_demo_override',
			},
		})

		expect(statusResult).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: demo fixture',
			source: 'http_demo_override',
		})
	})
})

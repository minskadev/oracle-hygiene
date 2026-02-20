import { describe, expect, test } from 'bun:test'
import { getFeedStatus } from './source'

describe('getFeedStatus', () => {
	const localChainSelector = '7759470850252068959'
	const sepoliaChainId = 11155111
	const observation = (updatedAtSeconds: bigint, observedAtSeconds: bigint) => ({
		freshnessObservation: {
			updatedAtSeconds,
			observedAtSeconds,
		},
	})

	test('returns UNKNOWN for feed when no freshness observation is provided', () => {
		const result = getFeedStatus(31337, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'FEED_NOT_FOUND',
			reason: 'FEED_NOT_FOUND: Feed not found in status list',
			source: 'static',
		})
	})

	test('returns UNKNOWN for sepolia feed when no freshness observation is provided', () => {
		const result = getFeedStatus(sepoliaChainId, '0x694AA1769357215DE4FAC081bf1f309aDC325306')

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'FEED_NOT_FOUND',
			reason: 'FEED_NOT_FOUND: Feed not found in status list',
			source: 'static',
		})
	})

	test('returns UNKNOWN when feed has no heartbeat metadata', () => {
		const result = getFeedStatus(31337, '0x1111111111111111111111111111111111111111')

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'FEED_NOT_FOUND',
			reason: 'FEED_NOT_FOUND: Feed not found in status list',
			source: 'static',
		})
	})

	test('returns UNKNOWN for invalid feed address without throwing', () => {
		const result = getFeedStatus(31337, 'not-an-address')

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'INVALID_FEED_ADDRESS',
			reason: 'INVALID_FEED_ADDRESS: Invalid feed address',
			source: 'static',
		})
	})

	test('returns NON_COMPLIANT with heartbeat code when age exceeds heartbeat threshold', () => {
		const result = getFeedStatus(
			31337,
			'0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
			observation(1000n, 4601n),
		)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'HEARTBEAT_EXCEEDED',
			reason:
				'HEARTBEAT_EXCEEDED: ageSeconds=3601 heartbeatSeconds=3600 updatedAt=1000 observedAt=4601',
			source: 'heartbeat',
		})
	})

	test('returns COMPLIANT with heartbeat code when age is within threshold', () => {
		const result = getFeedStatus(
			31337,
			'0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
			observation(1000n, 4599n),
		)

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'HEARTBEAT_OK',
			reason: 'HEARTBEAT_OK: ageSeconds=3599 heartbeatSeconds=3600',
			source: 'heartbeat',
		})
	})

	test('returns COMPLIANT from heartbeat metadata for configured feed', () => {
		const result = getFeedStatus(
			31337,
			'0xcccccccccccccccccccccccccccccccccccccccc',
			observation(1000n, 2000n),
		)

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'HEARTBEAT_OK',
			reason: 'HEARTBEAT_OK: ageSeconds=1000 heartbeatSeconds=3600',
			source: 'heartbeat',
		})
	})

	test('treats future updatedAt as zero-age edge case', () => {
		const result = getFeedStatus(
			31337,
			'0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
			observation(5000n, 4999n),
		)

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'HEARTBEAT_OK',
			reason: 'HEARTBEAT_OK: ageSeconds=0 heartbeatSeconds=3600',
			source: 'heartbeat',
		})
	})

	test('matches heartbeat feed addresses case-insensitively', () => {
		const result = getFeedStatus(
			sepoliaChainId,
			'0x694AA1769357215DE4FAC081BF1F309ADC325306',
			observation(1000n, 1200n),
		)

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'HEARTBEAT_OK',
			reason: 'HEARTBEAT_OK: ageSeconds=200 heartbeatSeconds=3600',
			source: 'heartbeat',
		})
	})

	test('uses local chain selector heartbeat metadata', () => {
		const result = getFeedStatus(
			localChainSelector,
			'0x3333333333333333333333333333333333333333',
			observation(1000n, 2801n),
		)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'HEARTBEAT_EXCEEDED',
			reason:
				'HEARTBEAT_EXCEEDED: ageSeconds=1801 heartbeatSeconds=1800 updatedAt=1000 observedAt=2801',
			source: 'heartbeat',
		})
	})
})

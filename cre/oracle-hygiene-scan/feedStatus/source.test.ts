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

	test('returns NON_COMPLIANT for deprecated feeds', () => {
		const result = getFeedStatus(31337, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Deprecated feed - stale heartbeat',
			source: 'static',
		})
	})

	test('returns COMPLIANT for recommended feeds', () => {
		const result = getFeedStatus(31337, '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'RECOMMENDED_FEED',
			reason: 'RECOMMENDED_FEED: Recommended active feed',
			source: 'static',
		})
	})

	test('returns UNKNOWN when feed is not in status list', () => {
		const result = getFeedStatus(31337, '0x3333333333333333333333333333333333333333')

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'FEED_NOT_FOUND',
			reason: 'FEED_NOT_FOUND: Feed not found in status list',
			source: 'static',
		})
	})

	test('matches feed address case-insensitively', () => {
		const result = getFeedStatus(31337, '0xAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Deprecated feed - stale heartbeat',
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

	test('resolves local chain selector fixture for demo deprecated feed', () => {
		const result = getFeedStatus(localChainSelector, '0x3333333333333333333333333333333333333333')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Demo: deprecated oracle feed used for local reproduction',
			source: 'static',
		})
	})

	test('resolves local chain selector fixture for demo recommended feed', () => {
		const result = getFeedStatus(localChainSelector, '0x4444444444444444444444444444444444444444')

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'RECOMMENDED_FEED',
			reason: 'RECOMMENDED_FEED: Demo: recommended oracle feed used for local reproduction',
			source: 'static',
		})
	})

	test('matches demo feed from local chain selector fixture case-insensitively', () => {
		const uppercaseDemoFeed = `0x${'3333333333333333333333333333333333333333'.toUpperCase()}`
		const result = getFeedStatus(localChainSelector, uppercaseDemoFeed)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Demo: deprecated oracle feed used for local reproduction',
			source: 'static',
		})
	})

	test('resolves Sepolia recommended fixture to COMPLIANT', () => {
		const result = getFeedStatus(sepoliaChainId, '0x694AA1769357215DE4FAC081bf1f309aDC325306')

		expect(result).toEqual({
			status: 'COMPLIANT',
			code: 'RECOMMENDED_FEED',
			reason: 'RECOMMENDED_FEED: Demo: deterministic COMPLIANT fixture for Sepolia runbook',
			source: 'static',
		})
	})

	test('resolves Sepolia deprecated fixture to NON_COMPLIANT', () => {
		const result = getFeedStatus(sepoliaChainId, '0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Demo: deterministic NON_COMPLIANT fixture for Sepolia runbook',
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

	test('returns COMPLIANT from heartbeat metadata even when static list is unknown', () => {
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

	test('preserves deprecated static precedence over heartbeat freshness', () => {
		const result = getFeedStatus(
			31337,
			'0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
			observation(1000n, 2000n),
		)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Deprecated feed - stale heartbeat',
			source: 'static',
		})
	})

	test('can skip deprecated static matches for HTTP-first resolution flow', () => {
		const result = getFeedStatus(31337, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', {
			includeDeprecatedStatic: false,
		})

		expect(result).toEqual({
			status: 'UNKNOWN',
			code: 'FEED_NOT_FOUND',
			reason: 'FEED_NOT_FOUND: Feed not found in status list',
			source: 'static',
		})
	})
})

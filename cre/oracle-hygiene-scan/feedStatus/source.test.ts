import { describe, expect, test } from 'bun:test'
import { getFeedStatus } from './source'

describe('getFeedStatus', () => {
	test('returns NON_COMPLIANT for deprecated feeds', () => {
		const result = getFeedStatus(31337, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			reason: 'Deprecated feed - stale heartbeat',
			source: 'static',
		})
	})

	test('returns COMPLIANT for recommended feeds', () => {
		const result = getFeedStatus(31337, '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')

		expect(result).toEqual({
			status: 'COMPLIANT',
			reason: 'Recommended active feed',
			source: 'static',
		})
	})

	test('returns UNKNOWN when feed is not in status list', () => {
		const result = getFeedStatus(31337, '0x3333333333333333333333333333333333333333')

		expect(result).toEqual({
			status: 'UNKNOWN',
			reason: 'Feed not found in status list',
			source: 'static',
		})
	})

	test('matches feed address case-insensitively', () => {
		const result = getFeedStatus(31337, '0xAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			reason: 'Deprecated feed - stale heartbeat',
			source: 'static',
		})
	})

	test('returns UNKNOWN for invalid feed address without throwing', () => {
		const result = getFeedStatus(31337, 'not-an-address')

		expect(result).toEqual({
			status: 'UNKNOWN',
			reason: 'Invalid feed address',
			source: 'static',
		})
	})
})

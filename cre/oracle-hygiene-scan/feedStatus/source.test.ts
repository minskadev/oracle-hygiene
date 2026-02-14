import { describe, expect, test } from 'bun:test'
import { getFeedStatus } from './source'

describe('getFeedStatus', () => {
	const localChainSelector = '7759470850252068959'
	const sepoliaChainId = 11155111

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

	test('resolves local chain selector fixture for demo deprecated feed', () => {
		const result = getFeedStatus(localChainSelector, '0x3333333333333333333333333333333333333333')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			reason: 'Demo: deprecated oracle feed used for local reproduction',
			source: 'static',
		})
	})

	test('matches demo feed from local chain selector fixture case-insensitively', () => {
		const uppercaseDemoFeed = `0x${'3333333333333333333333333333333333333333'.toUpperCase()}`
		const result = getFeedStatus(localChainSelector, uppercaseDemoFeed)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			reason: 'Demo: deprecated oracle feed used for local reproduction',
			source: 'static',
		})
	})

	test('resolves Sepolia recommended fixture to COMPLIANT', () => {
		const result = getFeedStatus(sepoliaChainId, '0x694AA1769357215DE4FAC081bf1f309aDC325306')

		expect(result).toEqual({
			status: 'COMPLIANT',
			reason: 'Demo: deterministic COMPLIANT fixture for Sepolia runbook',
			source: 'static',
		})
	})

	test('resolves Sepolia deprecated fixture to NON_COMPLIANT', () => {
		const result = getFeedStatus(sepoliaChainId, '0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43')

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			reason: 'Demo: deterministic NON_COMPLIANT fixture for Sepolia runbook',
			source: 'static',
		})
	})
})

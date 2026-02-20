import { afterEach, describe, expect, test } from 'bun:test'
import {
	getFeedStatusFromHttp,
	parseChainlinkDeprecatingFeeds,
	resetDeprecationHttpCacheForTests,
} from './http'

const SEPOLIA_DEMO_OVERRIDE = '0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43'
const LIVE_TEST_FEED = '0x9999999999999999999999999999999999999999'

const originalFetch = globalThis.fetch
const originalEnv = {
	ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_URL: process.env.ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_URL,
	ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_TIMEOUT_MS:
		process.env.ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_TIMEOUT_MS,
	ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_CACHE_TTL_MS:
		process.env.ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_CACHE_TTL_MS,
	ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_LIVE_ENABLED:
		process.env.ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_LIVE_ENABLED,
	ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED:
		process.env.ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED,
}

const restoreEnv = (): void => {
	for (const [key, value] of Object.entries(originalEnv)) {
		if (value === undefined) {
			delete process.env[key]
			continue
		}

		process.env[key] = value
	}
}

afterEach(() => {
	globalThis.fetch = originalFetch
	restoreEnv()
	resetDeprecationHttpCacheForTests()
})

describe('parseChainlinkDeprecatingFeeds', () => {
	test('extracts typed live entries from deprecating feed rows', () => {
		const html = `
			<table>
				<tr><th>Network</th><th>Feed</th><th>Deprecation Date</th></tr>
				<tr><td>Ethereum Sepolia</td><td>${LIVE_TEST_FEED}</td><td>2026-03-15</td></tr>
			</table>
		`

		const entries = parseChainlinkDeprecatingFeeds(html)

		expect(entries).toEqual([
			{
				chainId: '11155111',
				address: LIVE_TEST_FEED.toLowerCase(),
				reason: 'Chainlink lists this feed as deprecating on 2026-03-15',
				source: 'live',
			},
		])
	})

	test('handles format drift by returning no entries when network context is missing', () => {
		const html = `<div><p>Address only: ${LIVE_TEST_FEED}</p></div>`
		const entries = parseChainlinkDeprecatingFeeds(html)
		expect(entries).toEqual([])
	})
})

describe('getFeedStatusFromHttp', () => {
	test('returns live deprecation match when Chainlink page contains chain/address entry', async () => {
		globalThis.fetch = async () =>
			new Response(
				`<table><tr><td>Ethereum Sepolia</td><td>${LIVE_TEST_FEED}</td><td>2026-03-15</td></tr></table>`,
				{ status: 200 },
			)

		const result = await getFeedStatusFromHttp(11155111, LIVE_TEST_FEED)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason: 'DEPRECATED_FEED: Chainlink lists this feed as deprecating on 2026-03-15',
			source: 'http_live',
		})
	})

	test('uses demo override when no live deprecations are published and overrides are enabled', async () => {
		process.env.ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED = 'true'
		globalThis.fetch = async () =>
			new Response('No data feeds are scheduled for deprecation at this time.', { status: 200 })

		const result = await getFeedStatusFromHttp(11155111, SEPOLIA_DEMO_OVERRIDE)

		expect(result).toEqual({
			status: 'NON_COMPLIANT',
			code: 'DEPRECATED_FEED',
			reason:
				'DEPRECATED_FEED: Demo override (simulated): deterministic NON_COMPLIANT fixture for Sepolia runbook',
			source: 'http_demo_override',
		})
	})

	test('returns null when no live deprecations exist and demo overrides are disabled', async () => {
		process.env.ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED = 'false'
		globalThis.fetch = async () =>
			new Response('No data feeds are scheduled for deprecation at this time.', { status: 200 })

		const result = await getFeedStatusFromHttp(11155111, SEPOLIA_DEMO_OVERRIDE)
		expect(result).toBeNull()
	})
})

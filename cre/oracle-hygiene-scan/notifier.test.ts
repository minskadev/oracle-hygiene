import { describe, expect, test } from 'bun:test'
import type { EVMLog } from '@chainlink/cre-sdk'
import { OracleRegistry } from '../contracts/abi'
import { encodeAbiParameters, encodeEventTopics, hexToBytes, type Address, type Hex } from 'viem'
import {
	buildIncidentIssueBody,
	decodeOracleStatusUpdatedLog,
	NotificationDedupeCache,
	oracleRefToFeedAddress,
	parseReasonCodeAndDetail,
	selectGitHubRouteForProtocol,
	toIncidentKey,
	toNotificationDedupeKey,
} from './notifier'

const REGISTRY = '0x9999999999999999999999999999999999999999' as Address
const PROTOCOL = '0x1111111111111111111111111111111111111111' as Address
const OTHER_PROTOCOL = '0x1234567890123456789012345678901234567890' as Address
const ORACLE_REF =
	'0x000000000000000000000000aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' as Hex
const REPORTER = '0x2222222222222222222222222222222222222222' as Address
const TX_HASH = '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' as Hex
const BLOCK_HASH = '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb' as Hex

const buildOracleStatusUpdatedLog = (status: number, reason: string, logIndex: number): EVMLog => {
	const topics = encodeEventTopics({
		abi: OracleRegistry,
		eventName: 'OracleStatusUpdated',
		args: {
			protocol: PROTOCOL,
			oracleRef: ORACLE_REF,
			reporter: REPORTER,
		},
	})

	const data = encodeAbiParameters(
		[
			{ type: 'uint8', name: 'status' },
			{ type: 'string', name: 'reason' },
		],
		[status, reason],
	)

	return {
		address: hexToBytes(REGISTRY),
		topics: topics.map((topic) => hexToBytes(topic as Hex)),
		txHash: hexToBytes(TX_HASH),
		blockHash: hexToBytes(BLOCK_HASH),
		data: hexToBytes(data),
		eventSig: hexToBytes(topics[0] as Hex),
		txIndex: 0,
		index: logIndex,
		removed: false,
	} as EVMLog
}

describe('decodeOracleStatusUpdatedLog', () => {
	test('decodes NON_COMPLIANT status and reason from OracleStatusUpdated log', () => {
		const decoded = decodeOracleStatusUpdatedLog(
			buildOracleStatusUpdatedLog(2, 'HEARTBEAT_EXCEEDED: ageSeconds=3800 heartbeatSeconds=3600', 7),
		)

		expect(decoded).toEqual({
			protocol: PROTOCOL,
			oracleRef: ORACLE_REF,
			status: 2,
			reporter: REPORTER,
			reason: 'HEARTBEAT_EXCEEDED: ageSeconds=3800 heartbeatSeconds=3600',
		})
	})

	test('returns null for malformed log payloads', () => {
		const malformedLog = buildOracleStatusUpdatedLog(2, 'bad', 3)
		malformedLog.data = hexToBytes('0x1234')

		const decoded = decodeOracleStatusUpdatedLog(malformedLog)

		expect(decoded).toBeNull()
	})
})

describe('NotificationDedupeCache', () => {
	test('dedupes previously seen keys', () => {
		const cache = new NotificationDedupeCache(10)
		const key = toNotificationDedupeKey('11155111', TX_HASH, 12)

		expect(cache.remember(key)).toBe(true)
		expect(cache.remember(key)).toBe(false)
	})

	test('evicts oldest key once capacity is exceeded', () => {
		const cache = new NotificationDedupeCache(2)
		const keyA = toNotificationDedupeKey('11155111', TX_HASH, 1)
		const keyB = toNotificationDedupeKey('11155111', TX_HASH, 2)
		const keyC = toNotificationDedupeKey('11155111', TX_HASH, 3)

		expect(cache.remember(keyA)).toBe(true)
		expect(cache.remember(keyB)).toBe(true)
		expect(cache.remember(keyC)).toBe(true)
		expect(cache.remember(keyA)).toBe(true)
	})
})

describe('incident key + reason parsing', () => {
	test('parses reason code and detail', () => {
		const parsed = parseReasonCodeAndDetail(
			'DEPRECATED_FEED: Demo fixture still wired to deprecated feed',
		)

		expect(parsed).toEqual({
			reasonCode: 'DEPRECATED_FEED',
			reasonDetail: 'Demo fixture still wired to deprecated feed',
		})
	})

	test('falls back to full reason when detail is absent', () => {
		const parsed = parseReasonCodeAndDetail('HEARTBEAT_EXCEEDED')

		expect(parsed).toEqual({
			reasonCode: 'HEARTBEAT_EXCEEDED',
			reasonDetail: 'HEARTBEAT_EXCEEDED',
		})
	})

	test('incident key dedupes by reason code instead of changing detail', () => {
		const first = parseReasonCodeAndDetail('HEARTBEAT_EXCEEDED: ageSeconds=3700')
		const second = parseReasonCodeAndDetail('HEARTBEAT_EXCEEDED: ageSeconds=7500')

		expect(toIncidentKey('11155111', PROTOCOL, ORACLE_REF, first.reasonCode)).toEqual(
			toIncidentKey('11155111', PROTOCOL, ORACLE_REF, second.reasonCode),
		)
	})
})

describe('protocol route selection', () => {
	test('selects protocol-specific route case-insensitively', () => {
		const route = selectGitHubRouteForProtocol(
			[
				{
					protocolAddress: PROTOCOL,
					repository: 'org/default',
				},
				{
					protocolAddress: OTHER_PROTOCOL,
					repository: 'org/special',
				},
			],
			'0x1234567890123456789012345678901234567890',
		)

		expect(route?.repository).toBe('org/special')
	})

	test('returns undefined when no route matches protocol', () => {
		const route = selectGitHubRouteForProtocol(
			[
				{
					protocolAddress: PROTOCOL,
					repository: 'org/default',
				},
			],
			OTHER_PROTOCOL,
		)

		expect(route).toBeUndefined()
	})
})

describe('issue evidence helpers', () => {
	test('derives feed address from padded oracleRef', () => {
		expect(oracleRefToFeedAddress(ORACLE_REF)).toBe('0xaAaAaAaaAaAaAaaAaAAAAAAAAaaaAaAaAaaAaaAa')
	})

	test('buildIncidentIssueBody includes required evidence fields', () => {
		const body = buildIncidentIssueBody({
			chainId: '11155111',
			chainSelectorName: 'ethereum-testnet-sepolia',
			protocol: PROTOCOL,
			oracleRef: ORACLE_REF,
			feedAddress: oracleRefToFeedAddress(ORACLE_REF),
			reporter: REPORTER,
			reasonCode: 'DEPRECATED_FEED',
			reasonDetail: 'Demo deterministic non-compliant fixture',
			txHash: TX_HASH,
			txUrl: `https://sepolia.etherscan.io/tx/${TX_HASH}`,
			detectedAt: '2026-02-17T09:00:00.000Z',
			incidentKey: toIncidentKey('11155111', PROTOCOL, ORACLE_REF, 'DEPRECATED_FEED'),
			eventDedupeKey: toNotificationDedupeKey('11155111', TX_HASH, 4),
		})

		expect(body).toContain('Network/Chain')
		expect(body).toContain('Reason Code')
		expect(body).toContain('Reason Detail')
		expect(body).toContain('Tx Hash')
		expect(body).toContain('Explorer URL')
		expect(body).toContain('Detected At (UTC)')
		expect(body).toContain('Incident Key')
	})
})

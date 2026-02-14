import { describe, expect, test } from 'bun:test'
import type { EVMLog } from '@chainlink/cre-sdk'
import { OracleRegistry } from '../contracts/abi'
import { encodeAbiParameters, encodeEventTopics, hexToBytes, type Address, type Hex } from 'viem'
import {
	decodeOracleStatusUpdatedLog,
	NotificationDedupeCache,
	toNotificationDedupeKey,
} from './notifier'

const REGISTRY = '0x9999999999999999999999999999999999999999' as Address
const PROTOCOL = '0x1111111111111111111111111111111111111111' as Address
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
			status,
			reporter: REPORTER,
			reason,
		},
	})

	const data = encodeAbiParameters(
		[
			{
				type: 'uint8',
				name: 'status',
			},
			{
				type: 'string',
				name: 'reason',
			},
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
			buildOracleStatusUpdatedLog(2, 'Heartbeat stale for > 1h', 7),
		)

		expect(decoded).toEqual({
			protocol: PROTOCOL,
			oracleRef: ORACLE_REF,
			status: 2,
			reporter: REPORTER,
			reason: 'Heartbeat stale for > 1h',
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


import { bytesToHex, hexToBase64, type EVMLog } from '@chainlink/cre-sdk'
import { OracleRegistry } from '../contracts/abi'
import { decodeEventLog, encodeEventTopics, type Address, type Hex } from 'viem'

export const NON_COMPLIANT_STATUS_CODE = 2

const ORACLE_STATUS_UPDATED_EVENT_NAME = 'OracleStatusUpdated'

export type OracleStatusUpdatedEvent = {
	protocol: Address
	oracleRef: Hex
	status: number
	reporter: Address
	reason: string
}

const getOracleStatusUpdatedEventSignature = (): Hex => {
	const topics = encodeEventTopics({
		abi: OracleRegistry,
		eventName: ORACLE_STATUS_UPDATED_EVENT_NAME,
	})
	const eventSignature = topics[0]

	if (!eventSignature) {
		throw new Error('Failed to compute OracleStatusUpdated event signature')
	}

	return eventSignature as Hex
}

const ORACLE_STATUS_UPDATED_EVENT_SIGNATURE = getOracleStatusUpdatedEventSignature()

export const buildOracleStatusUpdatedLogTriggerConfig = (registryAddress: Address) => ({
	addresses: [hexToBase64(registryAddress)],
	topics: [
		{ values: [hexToBase64(ORACLE_STATUS_UPDATED_EVENT_SIGNATURE)] },
		{ values: [] },
		{ values: [] },
		{ values: [] },
	],
	confidence: 'CONFIDENCE_LEVEL_FINALIZED' as const,
})

export const decodeOracleStatusUpdatedLog = (log: EVMLog): OracleStatusUpdatedEvent | null => {
	try {
		const topics = log.topics.map((topic) => bytesToHex(topic))
		if (topics.length === 0) {
			return null
		}

		const decoded = decodeEventLog({
			abi: OracleRegistry,
			data: bytesToHex(log.data),
			topics: topics as [Hex, ...Hex[]],
			strict: true,
		})

		if (decoded.eventName !== ORACLE_STATUS_UPDATED_EVENT_NAME) {
			return null
		}

		const args = decoded.args as {
			protocol?: Address
			oracleRef?: Hex
			status?: number | bigint
			reporter?: Address
			reason?: string
		}

		if (!args.protocol || !args.oracleRef || args.status === undefined || !args.reporter) {
			return null
		}

		const statusCode = typeof args.status === 'bigint' ? Number(args.status) : args.status

		return {
			protocol: args.protocol,
			oracleRef: args.oracleRef,
			status: statusCode,
			reporter: args.reporter,
			reason: args.reason || '',
		}
	} catch {
		return null
	}
}

export const toNotificationDedupeKey = (
	chainId: string,
	txHash: Hex,
	logIndex: number,
): string => `${chainId}:${txHash}:${logIndex}`

export class NotificationDedupeCache {
	private readonly seen = new Set<string>()
	private readonly order: string[] = []

	constructor(private readonly maxEntries: number) {}

	remember(dedupeKey: string): boolean {
		if (this.seen.has(dedupeKey)) {
			return false
		}

		this.seen.add(dedupeKey)
		this.order.push(dedupeKey)

		if (this.order.length > this.maxEntries) {
			const oldest = this.order.shift()
			if (oldest) {
				this.seen.delete(oldest)
			}
		}

		return true
	}
}

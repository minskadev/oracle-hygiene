import {
	bytesToHex,
	type CronPayload,
	CronCapability,
	EVMClient,
	type EVMLog,
	encodeCallMsg,
	getNetwork,
	handler,
	hexToBase64,
	LATEST_BLOCK_NUMBER,
	Runner,
	type Runtime,
	type Workflow,
	TxStatus,
} from '@chainlink/cre-sdk'
import {
	type Abi,
	decodeFunctionResult,
	encodeFunctionData,
	type Address,
	isAddress,
	padHex,
	type Hex,
	zeroAddress,
} from 'viem'
import { z } from 'zod'
import { OracleRegistry, OracleRegistryReceiver } from '../contracts/abi'
import {
	classifyByHttpThenHeartbeat,
	maybeVerifyFeed,
	shouldSkipIdempotency,
} from './candidatePipeline'
import type { DiscoveryReadClient } from './discovery/adapters/types'
import type { FeedFreshnessObservation } from './feedStatus/source'
import { getFeedStatusFromHttp } from './feedStatus/http'
import {
	buildOracleStatusUpdatedLogTriggerConfig,
	NotificationDedupeCache,
	notifyNonCompliantIncident,
} from './notifier'
import { scanTargets } from './scan'
import { isChainlinkAggregator, type AggregatorReadClient } from './verify/aggregator'

const addressSchema = z.string().refine((value) => isAddress(value), {
	message: 'Invalid address',
})

const bytes32Schema = z.string().regex(/^0x[a-fA-F0-9]{64}$/, 'Invalid bytes32 value')

const staticAdapterSchema = z.object({
	type: z.literal('static'),
	feeds: z.array(z.string()).min(1),
})

const abiGetterAdapterSchema = z.object({
	type: z.literal('abi-getter'),
})

const protocolAdapterSchema = z.object({
	type: z.literal('protocol'),
	name: z.literal('demo'),
})

const targetSchema = z.object({
	chainId: z.union([z.number().int().nonnegative(), z.string().regex(/^\d+$/)]),
	protocolAddress: z.string(),
	label: z.string().optional(),
	verifyFeeds: z.boolean().optional(),
	adapter: z.discriminatedUnion('type', [
		staticAdapterSchema,
		abiGetterAdapterSchema,
		protocolAdapterSchema,
	]),
})

const findingSchema = z
	.object({
		protocolAddress: addressSchema,
		oracleRef: bytes32Schema.optional(),
		feedAddress: addressSchema.optional(),
		status: z.enum(['COMPLIANT', 'NON_COMPLIANT']),
		reason: z.string().optional(),
	})
	.superRefine((finding, ctx) => {
		if (!finding.oracleRef && !finding.feedAddress) {
			ctx.addIssue({
				code: z.ZodIssueCode.custom,
				message: 'Each finding requires oracleRef or feedAddress',
			})
		}

		if (finding.status === 'NON_COMPLIANT' && (!finding.reason || finding.reason.length === 0)) {
			ctx.addIssue({
				code: z.ZodIssueCode.custom,
				message: 'reason is required when status is NON_COMPLIANT',
			})
		}
	})

const githubIncidentSchema = z.object({
	enabled: z.boolean().optional(),
	repository: z.string().min(1).optional(),
	token: z.string().min(1).optional(),
	tokenSecretId: z.string().min(1).optional(),
	tokenSecretNamespace: z.string().min(1).optional(),
	labels: z.array(z.string().min(1)).optional(),
	assignee: z.string().min(1).optional(),
	commentOnRepeat: z.boolean().optional(),
	issueTitlePrefix: z.string().min(1).optional(),
	routes: z
		.array(
			z.object({
				protocolAddress: addressSchema,
				enabled: z.boolean().optional(),
				repository: z.string().min(1).optional(),
				token: z.string().min(1).optional(),
				tokenSecretId: z.string().min(1).optional(),
				tokenSecretNamespace: z.string().min(1).optional(),
				labels: z.array(z.string().min(1)).optional(),
				assignee: z.string().min(1).optional(),
				commentOnRepeat: z.boolean().optional(),
				issueTitlePrefix: z.string().min(1).optional(),
			}),
		)
		.optional(),
})

const configSchema = z.object({
	schedule: z.string(),
	verifyFeeds: z.boolean().optional(),
	feedStatus: z
		.object({
			demoDeprecationOverridesEnabled: z.boolean().optional(),
		})
		.optional(),
	evm: z.object({
		chainSelectorName: z.string(),
		isTestnet: z.boolean(),
		registryAddress: addressSchema.optional(),
		reportReceiverAddress: addressSchema,
		gasLimit: z.string(),
	}),
	notifications: z
		.object({
			github: githubIncidentSchema.optional(),
		})
		.optional(),
	targets: z.array(targetSchema).min(1),
})

type Config = z.infer<typeof configSchema>
type Finding = z.infer<typeof findingSchema>
type ReportStatus = 'UNKNOWN' | 'COMPLIANT' | 'NON_COMPLIANT'
type TargetRunStats = {
	discoveredCandidates: number
	verifiedFeeds: number
	skippedNonFeeds: number
	compliantFeeds: number
	unknownFeeds: number
	nonCompliantFeeds: number
	submittedTxHashes: string[]
	skippedDuplicateReports: number
}

const TESTNET_EXPLORER_TX_BASE_URLS: Record<string, string> = {
	'11155111': 'https://sepolia.etherscan.io/tx/',
}

const DEFAULT_EVENT_DEDUPE_CACHE_SIZE = 4096

const eventDedupeCache = new NotificationDedupeCache(DEFAULT_EVENT_DEDUPE_CACHE_SIZE)

type LogPrimitive = string | number | boolean | bigint
type LogFields = Record<string, LogPrimitive | undefined>

const feedAddressToOracleRef = (feedAddress: Address): Hex => {
	return padHex(feedAddress as Hex, { size: 32 })
}

const resolveOracleRef = (finding: Finding): Hex => {
	if (finding.oracleRef) {
		return finding.oracleRef as Hex
	}

	return feedAddressToOracleRef(finding.feedAddress as Address)
}

const toErrorMessage = (error: unknown): string => {
	if (error instanceof Error && error.message.length > 0) {
		return error.message
	}

	return String(error)
}

const logKeyValues = (runtime: Runtime<Config>, label: string, fields: LogFields): void => {
	const parts: string[] = []
	for (const [key, value] of Object.entries(fields)) {
		if (value === undefined) {
			continue
		}
		parts.push(`${key}=${String(value)}`)
	}

	runtime.log(`${label}${parts.length > 0 ? ` ${parts.join(' ')}` : ''}`)
}

const nowUnixSeconds = (): bigint => BigInt(Math.floor(Date.now() / 1000))

const toBigIntValue = (value: unknown): bigint | undefined => {
	if (typeof value === 'bigint') {
		return value
	}

	if (typeof value === 'number' && Number.isInteger(value)) {
		return BigInt(value)
	}

	if (typeof value === 'string' && /^-?\d+$/.test(value)) {
		return BigInt(value)
	}

	return undefined
}

const resolveObservationTimestampSeconds = (payload: CronPayload): bigint => {
	const scheduledExecutionTime = payload.scheduledExecutionTime as unknown
	if (typeof scheduledExecutionTime !== 'object' || scheduledExecutionTime === null) {
		return nowUnixSeconds()
	}

	const bySecondsField = toBigIntValue(
		(scheduledExecutionTime as { seconds?: unknown }).seconds,
	)
	if (bySecondsField !== undefined) {
		return bySecondsField
	}

	const toDate = (scheduledExecutionTime as { toDate?: () => Date }).toDate
	if (typeof toDate === 'function') {
		const date = toDate()
		if (date instanceof Date && !Number.isNaN(date.getTime())) {
			return BigInt(Math.floor(date.getTime() / 1000))
		}
	}

	return nowUnixSeconds()
}

const resolveExplorerTxBaseUrl = (chainId: string, isTestnet: boolean): string | undefined => {
	if (!isTestnet) {
		return undefined
	}

	return TESTNET_EXPLORER_TX_BASE_URLS[chainId]
}

const resolveNetworkOrThrow = (config: Config) => {
	const network = getNetwork({
		chainFamily: 'evm',
		chainSelectorName: config.evm.chainSelectorName,
		isTestnet: config.evm.isTestnet,
	})

	if (!network) {
		throw new Error(`Network not found for chain selector name: ${config.evm.chainSelectorName}`)
	}

	return network
}

const readContractViaEvmClient = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
	params: {
		address: Address
		abi: Abi
		functionName: string
		args?: readonly unknown[]
	},
): unknown => {
	const callData = encodeFunctionData({
		abi: params.abi,
		functionName: params.functionName,
		args: params.args,
	})

	const response = evmClient.callContract(runtime, {
		call: encodeCallMsg({
			from: zeroAddress,
			to: params.address,
			data: callData,
		}),
		blockNumber: LATEST_BLOCK_NUMBER,
	})

	return decodeFunctionResult({
		abi: params.abi,
		functionName: params.functionName,
		data: bytesToHex(response.result().data),
	})
}

const createDiscoveryReadClient = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
): DiscoveryReadClient => {
	return {
		readContract: ({ address, abi, functionName, args }) =>
			readContractViaEvmClient(runtime, evmClient, {
				address,
				abi,
				functionName,
				args,
			}),
	}
}

const createAggregatorVerifierClient = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
): AggregatorReadClient => {
	return {
		readContract: ({ address, abi, functionName }) =>
			readContractViaEvmClient(runtime, evmClient, {
				address,
				abi: abi as Abi,
				functionName,
			}),
	}
}

const submitFinding = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
	config: Config,
	finding: Finding,
	index: number,
	explorerTxBaseUrl?: string,
): string => {
	const oracleRef = resolveOracleRef(finding)

	const callData =
		finding.status === 'COMPLIANT'
			? encodeFunctionData({
					abi: OracleRegistry,
					functionName: 'reportCompliant',
					args: [finding.protocolAddress as Address, oracleRef],
				})
			: encodeFunctionData({
					abi: OracleRegistry,
					functionName: 'reportNonCompliant',
					args: [finding.protocolAddress as Address, oracleRef, finding.reason as string],
				})

	const reportResponse = runtime
		.report({
			encodedPayload: hexToBase64(callData),
			encoderName: 'evm',
			signingAlgo: 'ecdsa',
			hashingAlgo: 'keccak256',
		})
		.result()

	const response = evmClient
		.writeReport(runtime, {
			receiver: config.evm.reportReceiverAddress as Address,
			report: reportResponse,
			gasConfig: {
				gasLimit: config.evm.gasLimit,
			},
		})
		.result()

	if (response.txStatus !== TxStatus.SUCCESS) {
		throw new Error(`Failed to submit finding ${index}: ${response.errorMessage || response.txStatus}`)
	}

	const txHash = bytesToHex(response.txHash || new Uint8Array(32))
	const txUrl = explorerTxBaseUrl ? `${explorerTxBaseUrl}${txHash}` : undefined
		logKeyValues(runtime, 'findingSubmitted', {
			index,
			status: finding.status,
			protocol: finding.protocolAddress,
			oracleRef,
			txHash,
			txUrl,
		})

	return txHash
}

const getReportStatusFromCode = (statusCode: number | bigint): ReportStatus => {
	if (statusCode === 1 || statusCode === 1n) {
		return 'COMPLIANT'
	}

	if (statusCode === 2 || statusCode === 2n) {
		return 'NON_COMPLIANT'
	}

	return 'UNKNOWN'
}

const resolveRegistryAddress = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
): Address | undefined => {
	try {
		const callData = encodeFunctionData({
			abi: OracleRegistryReceiver,
			functionName: 'REGISTRY',
		})

		const response = evmClient.callContract(runtime, {
			call: encodeCallMsg({
				from: zeroAddress,
				to: runtime.config.evm.reportReceiverAddress as Address,
				data: callData,
			}),
			blockNumber: LATEST_BLOCK_NUMBER,
		})

		const registryAddress = decodeFunctionResult({
			abi: OracleRegistryReceiver,
			functionName: 'REGISTRY',
			data: bytesToHex(response.result().data),
		}) as Address

		if (!isAddress(registryAddress)) {
			runtime.log(`idempotency registry lookup returned invalid address=${String(registryAddress)}`)
			return undefined
		}

		runtime.log(`idempotency registry lookup succeeded registry=${registryAddress}`)
		return registryAddress
	} catch (error) {
		runtime.log(`idempotency registry lookup failed: ${toErrorMessage(error)}; continuing with submits`)
		return undefined
	}
}

const hasMatchingReport = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
	registryAddress: Address,
	finding: Finding,
): boolean => {
	const oracleRef = resolveOracleRef(finding)

	try {
		const callData = encodeFunctionData({
			abi: OracleRegistry,
			functionName: 'reports',
			args: [finding.protocolAddress as Address, oracleRef],
		})

		const response = evmClient.callContract(runtime, {
			call: encodeCallMsg({
				from: zeroAddress,
				to: registryAddress,
				data: callData,
			}),
			blockNumber: LATEST_BLOCK_NUMBER,
		})

		const report = decodeFunctionResult({
			abi: OracleRegistry,
			functionName: 'reports',
			data: bytesToHex(response.result().data),
		}) as readonly [number | bigint, bigint, Address, string]

		const existingStatus = getReportStatusFromCode(report[0])
		const existingReason = report[3]

		const isDuplicate =
			finding.status === 'COMPLIANT'
				? existingStatus === 'COMPLIANT'
				: existingStatus === 'NON_COMPLIANT' && existingReason === (finding.reason as string)

		if (isDuplicate) {
			runtime.log(
				`Skipping duplicate ${finding.status} report protocol=${finding.protocolAddress} oracleRef=${oracleRef} existingStatus=${existingStatus} existingReason=${existingReason || '-'}`,
			)
		}

		return isDuplicate
	} catch (error) {
		runtime.log(
			`idempotency report read failed protocol=${finding.protocolAddress} oracleRef=${oracleRef}: ${toErrorMessage(error)}; continuing with submit`,
		)
		return false
	}
}

const onOracleStatusUpdatedLog = (runtime: Runtime<Config>, log: EVMLog): string => {
	const network = resolveNetworkOrThrow(runtime.config)
	const result = notifyNonCompliantIncident(runtime, {
		log,
		chainId: network.chainId,
		chainSelectorName: runtime.config.evm.chainSelectorName,
		isTestnet: runtime.config.evm.isTestnet,
		dedupeCache: eventDedupeCache,
		githubConfig: runtime.config.notifications?.github,
	})

		logKeyValues(runtime, 'nonCompliantIncidentResult', {
			notified: result.notified,
			reason: result.reason || '-',
			errorMessage: result.errorMessage || '-',
			action: result.action || '-',
			incidentKey: result.incidentKey || '-',
			issueUrl: result.issueUrl || '-',
			eventDedupeKey: result.eventDedupeKey || '-',
		})

	return JSON.stringify(result)
}

const onCronTrigger = async (runtime: Runtime<Config>, payload: CronPayload): Promise<string> => {
	if (!payload.scheduledExecutionTime) {
		throw new Error('Scheduled execution time is required')
	}

	const network = resolveNetworkOrThrow(runtime.config)

	const evmClient = new EVMClient(network.chainSelector.selector)
	const explorerTxBaseUrl = resolveExplorerTxBaseUrl(network.chainId, runtime.config.evm.isTestnet)
	if (runtime.config.evm.isTestnet) {
		runtime.log(
			explorerTxBaseUrl
				? `txExplorer configured chainId=${network.chainId} txBaseUrl=${explorerTxBaseUrl}`
				: `txExplorer unavailable chainId=${network.chainId}`,
		)
	}
	const discoveredFeeds = await scanTargets(runtime.config, {
		log: (message: string) => runtime.log(message),
		readClient: createDiscoveryReadClient(runtime, evmClient),
	})

	const verifierClient = createAggregatorVerifierClient(runtime, evmClient)
	const shouldVerifyFeeds = runtime.config.verifyFeeds ?? true
	const observedAtSeconds = resolveObservationTimestampSeconds(payload)
	const registryAddress = resolveRegistryAddress(runtime, evmClient)
	const targetStats: TargetRunStats[] = runtime.config.targets.map(() => ({
		discoveredCandidates: 0,
		verifiedFeeds: 0,
		skippedNonFeeds: 0,
		compliantFeeds: 0,
		unknownFeeds: 0,
		nonCompliantFeeds: 0,
		submittedTxHashes: [],
		skippedDuplicateReports: 0,
	}))

	let compliantCount = 0
	let unknownCount = 0

	for (const [index, discoveredFeed] of discoveredFeeds.entries()) {
		const stats = targetStats[discoveredFeed.targetIndex]
		const targetConfig = runtime.config.targets[discoveredFeed.targetIndex]
		const shouldVerifyCandidate = targetConfig?.verifyFeeds ?? shouldVerifyFeeds
		let freshnessObservation: FeedFreshnessObservation | undefined
			logKeyValues(runtime, 'discoveredCandidate', {
				targetIndex: discoveredFeed.targetIndex,
				label: discoveredFeed.label || '-',
				protocolAddress: discoveredFeed.protocolAddress,
				candidateAddress: discoveredFeed.feedAddress,
				adapterType: discoveredFeed.adapterType || '-',
			})
		if (stats) {
				stats.discoveredCandidates += 1
			}

			const httpStatusResult = await getFeedStatusFromHttp(
				discoveredFeed.chainId,
				discoveredFeed.feedAddress,
				{
					demoDeprecationOverridesEnabled:
						runtime.config.feedStatus?.demoDeprecationOverridesEnabled,
				},
		)
		const isDeprecatedByHttp = httpStatusResult?.code === 'DEPRECATED_FEED'
		const verificationDecision = await maybeVerifyFeed({
			shouldVerifyCandidate,
			isDeprecatedByHttp,
			observedAtSeconds,
			verifyAggregator: async () =>
				isChainlinkAggregator(verifierClient, discoveredFeed.feedAddress),
		})

		if (verificationDecision.kind === 'bypassed_deprecated') {
			runtime.log(
				`feedVerification bypassed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=deprecated_status_from_http source=${httpStatusResult?.source}`,
			)
		} else if (verificationDecision.kind === 'bypassed_config') {
			runtime.log(
				`feedVerification bypassed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=verifyFeeds=false targetIndex=${discoveredFeed.targetIndex}`,
			)
		} else if (verificationDecision.kind === 'degraded_call_limit') {
			runtime.log(
				`feedVerification degraded protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=${verificationDecision.reason}; continuing without freshnessObservation`,
			)
		} else if (verificationDecision.kind === 'skipped_non_feed') {
			if (stats) {
				stats.skippedNonFeeds += 1
			}

			runtime.log(
				`feedVerification skipped protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=${verificationDecision.reason}`,
			)
			continue
		} else {
			if (stats) {
				stats.verifiedFeeds += 1
			}

			runtime.log(
				`feedVerification passed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} result=aggregatorV3`,
			)
			freshnessObservation = verificationDecision.freshnessObservation
		}

		const statusResult = classifyByHttpThenHeartbeat({
			chainId: discoveredFeed.chainId,
			feedAddress: discoveredFeed.feedAddress,
			httpStatusResult,
			freshnessObservation,
		})
			logKeyValues(runtime, 'feedClassification', {
				protocolAddress: discoveredFeed.protocolAddress,
				candidateAddress: discoveredFeed.feedAddress,
				status: statusResult.status,
				code: statusResult.code,
				reason: statusResult.reason,
				source: statusResult.source,
			})

		if (statusResult.status === 'UNKNOWN') {
			unknownCount += 1
			if (stats) {
				stats.unknownFeeds += 1
			}
			runtime.log(
				`feedClassification skipped protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=status=UNKNOWN`,
			)
			continue
		}

		let finding: Finding
		if (statusResult.status === 'COMPLIANT') {
			compliantCount += 1
			if (stats) {
				stats.compliantFeeds += 1
			}

			finding = {
				protocolAddress: discoveredFeed.protocolAddress,
				feedAddress: discoveredFeed.feedAddress,
				status: 'COMPLIANT',
			}
		} else {
			if (stats) {
				stats.nonCompliantFeeds += 1
			}

			finding = {
				protocolAddress: discoveredFeed.protocolAddress,
				feedAddress: discoveredFeed.feedAddress,
				status: 'NON_COMPLIANT',
				reason: statusResult.reason,
			}
		}

		const skipIdempotencyRead = shouldSkipIdempotency({
			statusSource: statusResult.source,
			verificationDecision,
		})
		if (skipIdempotencyRead) {
			runtime.log(
				`idempotency skipped protocol=${finding.protocolAddress} oracleRef=${resolveOracleRef(finding)} reason=${statusResult.source === 'http_demo_override' ? 'http_demo_override' : 'verification_call_limit'}`,
			)
		} else if (registryAddress && hasMatchingReport(runtime, evmClient, registryAddress, finding)) {
				if (stats) {
					stats.skippedDuplicateReports += 1
				}
				continue
			}

		const txHash = submitFinding(runtime, evmClient, runtime.config, finding, index, explorerTxBaseUrl)
		if (stats) {
			stats.submittedTxHashes.push(txHash)
		}
	}

	for (const [index, target] of runtime.config.targets.entries()) {
		const stats = targetStats[index]
				logKeyValues(runtime, 'targetSummary', {
					targetIndex: index,
					label: target.label || '-',
					protocol: target.protocolAddress,
					discoveredCandidates: stats.discoveredCandidates,
					verifiedFeeds: stats.verifiedFeeds,
					skippedNonFeeds: stats.skippedNonFeeds,
					compliant: stats.compliantFeeds,
					unknown: stats.unknownFeeds,
					nonCompliant: stats.nonCompliantFeeds,
					skippedDuplicateReports: stats.skippedDuplicateReports,
					submittedCount: stats.submittedTxHashes.length,
				})
				runtime.log(`targetTxHashes targetIndex=${index} txHashes=[${stats.submittedTxHashes.join(',')}]`)
			}

			logKeyValues(runtime, 'statusSummary', {
				discoveredCandidates: discoveredFeeds.length,
				verifiedFeeds: targetStats.reduce((sum, stats) => sum + stats.verifiedFeeds, 0),
				skippedNonFeeds: targetStats.reduce((sum, stats) => sum + stats.skippedNonFeeds, 0),
				nonCompliant: targetStats.reduce((sum, stats) => sum + stats.nonCompliantFeeds, 0),
				compliant: compliantCount,
				unknown: unknownCount,
				skippedDuplicateReports: targetStats.reduce(
					(sum, stats) => sum + stats.skippedDuplicateReports,
					0,
				),
				submitted: targetStats.reduce((sum, stats) => sum + stats.submittedTxHashes.length, 0),
			})

	return JSON.stringify({
		discoveredCandidates: discoveredFeeds.length,
		targetStats,
		compliantCount,
		unknownCount,
	})
}

const initWorkflow = (config: Config): Workflow<Config> => {
	const cronTrigger = new CronCapability()
	const cronHandler = handler(
		cronTrigger.trigger({
			schedule: config.schedule,
		}),
		onCronTrigger,
	)

	if (config.evm.registryAddress) {
		const network = resolveNetworkOrThrow(config)
		const evmClient = new EVMClient(network.chainSelector.selector)
		return [
			cronHandler,
			handler(
				evmClient.logTrigger(
					buildOracleStatusUpdatedLogTriggerConfig(config.evm.registryAddress as Address),
				),
				onOracleStatusUpdatedLog,
			),
		]
	}

	return [cronHandler]
}

export async function main() {
	const runner = await Runner.newRunner<Config>({
		configSchema,
	})
	await runner.run(initWorkflow)
}

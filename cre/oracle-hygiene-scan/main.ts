import {
	bytesToHex,
	type CronPayload,
	CronCapability,
	EVMClient,
	encodeCallMsg,
	getNetwork,
	handler,
	hexToBase64,
	HTTPClient,
	LATEST_BLOCK_NUMBER,
	type NodeRuntime,
	ok,
	Runner,
	type EVMLog,
	type Runtime,
	text,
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
import { OracleRegistry } from '../contracts/abi'
import type { DiscoveryReadClient } from './discovery/adapters/types'
import { getFeedStatus } from './feedStatus/source'
import {
	buildOracleStatusUpdatedLogTriggerConfig,
	decodeOracleStatusUpdatedLog,
	NON_COMPLIANT_STATUS_CODE,
	NotificationDedupeCache,
	toNotificationDedupeKey,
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

const slackNotificationSchema = z
	.object({
		enabled: z.boolean().optional(),
		webhookUrl: z.string().url().optional(),
		webhookSecretId: z.string().min(1).optional(),
		webhookSecretNamespace: z.string().min(1).optional(),
	})
	.superRefine((value, ctx) => {
		if (!value.webhookUrl && !value.webhookSecretId) {
			ctx.addIssue({
				code: z.ZodIssueCode.custom,
				message: 'notifications.slack requires webhookUrl or webhookSecretId',
			})
		}
	})

const configSchema = z.object({
	schedule: z.string(),
	verifyFeeds: z.boolean().optional(),
	evm: z.object({
		chainSelectorName: z.string(),
		isTestnet: z.boolean(),
		registryAddress: addressSchema,
		reportReceiverAddress: addressSchema,
		gasLimit: z.string(),
	}),
	notifications: z
		.object({
			slack: slackNotificationSchema.optional(),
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

const DEFAULT_NOTIFICATION_DEDUPE_CACHE_SIZE = 4096
const SLACK_SECRET_NAMESPACE_DEFAULT = 'secretsNames'

const notificationDedupeCache = new NotificationDedupeCache(DEFAULT_NOTIFICATION_DEDUPE_CACHE_SIZE)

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

const buildNonCompliantSlackText = (params: {
	chainId: string
	chainSelectorName: string
	protocol: Address
	oracleRef: Hex
	reporter: Address
	reason: string
	txHash: Hex
	txUrl?: string
	dedupeKey: string
}): string => {
	const lines = [
		'*Oracle Hygiene Alert*',
		'Status: NON_COMPLIANT',
		`Network: ${params.chainSelectorName} (${params.chainId})`,
		`Protocol: ${params.protocol}`,
		`Oracle Ref: ${params.oracleRef}`,
		`Reporter: ${params.reporter}`,
		`Reason: ${params.reason || 'n/a'}`,
		`Tx Hash: ${params.txHash}`,
		`Dedupe Key: ${params.dedupeKey}`,
		'Action: review the tx and remediate the oracle/feed configuration.',
	]

	if (params.txUrl) {
		lines.push(`Explorer: ${params.txUrl}`)
	}

	return lines.join('\n')
}

const resolveSlackWebhookUrl = (runtime: Runtime<Config>): string | undefined => {
	const slackConfig = runtime.config.notifications?.slack
	if (!slackConfig || slackConfig.enabled === false) {
		return undefined
	}

	if (slackConfig.webhookUrl) {
		return slackConfig.webhookUrl
	}

	if (!slackConfig.webhookSecretId) {
		return undefined
	}

	try {
		const secret = runtime
			.getSecret({
				id: slackConfig.webhookSecretId,
				namespace: slackConfig.webhookSecretNamespace || SLACK_SECRET_NAMESPACE_DEFAULT,
			})
			.result()
		return secret.value
	} catch (error) {
		runtime.log(
			`nonCompliantNotifier failed to load Slack webhook secret id=${slackConfig.webhookSecretId}: ${toErrorMessage(error)}`,
		)
		return undefined
	}
}

const sendSlackNotification = (
	runtime: Runtime<Config>,
	webhookUrl: string,
	payload: {
		text: string
	},
): void => {
	const runtimeForHttp = runtime as unknown as NodeRuntime<Config>
	const httpClient = new HTTPClient()
	const response = httpClient
		.sendRequest(runtimeForHttp, {
			url: webhookUrl,
			method: 'POST',
			headers: {
				'Content-Type': 'application/json',
			},
			body: Buffer.from(JSON.stringify(payload), 'utf8').toString('base64'),
		})
		.result()

	if (!ok(response)) {
		throw new Error(`Slack webhook request failed status=${response.statusCode} body=${text(response)}`)
	}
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
	runtime.log(
		`Submitted finding ${index} status=${finding.status} protocol=${finding.protocolAddress} oracleRef=${oracleRef} txHash=${txHash}${txUrl ? ` txUrl=${txUrl}` : ''}`,
	)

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
	if (log.removed) {
		runtime.log('nonCompliantNotifier skipped removed log')
		return JSON.stringify({
			notified: false,
			reason: 'removed-log',
		})
	}

	const network = resolveNetworkOrThrow(runtime.config)
	const decoded = decodeOracleStatusUpdatedLog(log)

	if (!decoded) {
		runtime.log('nonCompliantNotifier skipped undecodable log')
		return JSON.stringify({
			notified: false,
			reason: 'decode-failed',
		})
	}

	if (decoded.status !== NON_COMPLIANT_STATUS_CODE) {
		return JSON.stringify({
			notified: false,
			reason: 'status-not-non-compliant',
		})
	}

	const txHash = bytesToHex(log.txHash) as Hex
	const dedupeKey = toNotificationDedupeKey(network.chainId, txHash, log.index)

	if (!notificationDedupeCache.remember(dedupeKey)) {
		runtime.log(
			`nonCompliantNotifier skipped duplicate event chainId=${network.chainId} txHash=${txHash} logIndex=${log.index}`,
		)
		return JSON.stringify({
			notified: false,
			reason: 'duplicate-event',
			dedupeKey,
		})
	}

	const webhookUrl = resolveSlackWebhookUrl(runtime)
	if (!webhookUrl) {
		runtime.log('nonCompliantNotifier skipped due to missing Slack webhook config')
		return JSON.stringify({
			notified: false,
			reason: 'missing-webhook',
			dedupeKey,
		})
	}

	const txBaseUrl = resolveExplorerTxBaseUrl(network.chainId, runtime.config.evm.isTestnet)
	const txUrl = txBaseUrl ? `${txBaseUrl}${txHash}` : undefined
	const slackText = buildNonCompliantSlackText({
		chainId: network.chainId,
		chainSelectorName: runtime.config.evm.chainSelectorName,
		protocol: decoded.protocol,
		oracleRef: decoded.oracleRef,
		reporter: decoded.reporter,
		reason: decoded.reason,
		txHash,
		txUrl,
		dedupeKey,
	})

	sendSlackNotification(runtime, webhookUrl, {
		text: slackText,
	})

	runtime.log(
		`nonCompliantNotifier sent alert chainId=${network.chainId} protocol=${decoded.protocol} oracleRef=${decoded.oracleRef} txHash=${txHash} dedupeKey=${dedupeKey}`,
	)

	return JSON.stringify({
		notified: true,
		channel: 'slack-webhook',
		dedupeKey,
		protocol: decoded.protocol,
		oracleRef: decoded.oracleRef,
		txHash,
		txUrl,
	})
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
	const registryAddress = runtime.config.evm.registryAddress as Address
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
		runtime.log(
			`discoveredCandidate targetIndex=${discoveredFeed.targetIndex} label=${discoveredFeed.label || '-'} protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} adapterType=${discoveredFeed.adapterType || '-'}`,
		)
		if (stats) {
			stats.discoveredCandidates += 1
		}

		if (shouldVerifyFeeds) {
			const verification = await isChainlinkAggregator(verifierClient, discoveredFeed.feedAddress)
			if (!verification.ok) {
				if (stats) {
					stats.skippedNonFeeds += 1
				}

				runtime.log(
					`feedVerification skipped protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=${verification.reason || 'unknown'}`,
				)
				continue
			}

			runtime.log(
				`feedVerification passed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} result=aggregatorV3`,
			)
		} else {
			runtime.log(
				`feedVerification bypassed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=verifyFeeds=false`,
			)
		}

		if (stats) {
			stats.verifiedFeeds += 1
		}

		const statusResult = getFeedStatus(discoveredFeed.chainId, discoveredFeed.feedAddress)
		runtime.log(
			`feedClassification protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} status=${statusResult.status} reason=${statusResult.reason} source=${statusResult.source}`,
		)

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

		if (registryAddress && hasMatchingReport(runtime, evmClient, registryAddress, finding)) {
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
		runtime.log(
			`targetIndex=${index} label=${target.label || '-'} protocol=${target.protocolAddress} discoveredCandidates=${stats.discoveredCandidates} verifiedFeeds=${stats.verifiedFeeds} skippedNonFeeds=${stats.skippedNonFeeds} compliant=${stats.compliantFeeds} unknown=${stats.unknownFeeds} nonCompliant=${stats.nonCompliantFeeds} skippedDuplicateReports=${stats.skippedDuplicateReports} txHashes=[${stats.submittedTxHashes.join(',')}]`,
		)
	}

	runtime.log(
		`statusSummary discoveredCandidates=${discoveredFeeds.length} verifiedFeeds=${targetStats.reduce((sum, stats) => sum + stats.verifiedFeeds, 0)} skippedNonFeeds=${targetStats.reduce((sum, stats) => sum + stats.skippedNonFeeds, 0)} nonCompliant=${targetStats.reduce((sum, stats) => sum + stats.nonCompliantFeeds, 0)} compliant=${compliantCount} unknown=${unknownCount} skippedDuplicateReports=${targetStats.reduce((sum, stats) => sum + stats.skippedDuplicateReports, 0)} submitted=${targetStats.reduce((sum, stats) => sum + stats.submittedTxHashes.length, 0)}`,
	)

	return JSON.stringify({
		discoveredCandidates: discoveredFeeds.length,
		targetStats,
		compliantCount,
		unknownCount,
	})
}

const initWorkflow = (config: Config) => {
	const cronTrigger = new CronCapability()
	const network = resolveNetworkOrThrow(config)
	const evmClient = new EVMClient(network.chainSelector.selector)
	const oracleStatusUpdatedTrigger = evmClient.logTrigger(
		buildOracleStatusUpdatedLogTriggerConfig(config.evm.registryAddress as Address),
	)

	return [
		handler(
			cronTrigger.trigger({
				schedule: config.schedule,
			}),
			onCronTrigger,
		),
		handler(oracleStatusUpdatedTrigger, onOracleStatusUpdatedLog),
	]
}

export async function main() {
	const runner = await Runner.newRunner<Config>({
		configSchema,
	})
	await runner.run(initWorkflow)
}

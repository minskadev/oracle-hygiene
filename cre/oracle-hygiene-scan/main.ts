import {
	bytesToHex,
	type CronPayload,
	CronCapability,
	EVMClient,
	encodeCallMsg,
	getNetwork,
	handler,
	hexToBase64,
	LATEST_BLOCK_NUMBER,
	Runner,
	type Runtime,
	TxStatus,
} from '@chainlink/cre-sdk'
import {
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
import { discoverAbiGetterFeedAddresses } from './discovery/abiGetter'
import { getFeedStatus } from './feedStatus/source'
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

const targetSchema = z.object({
	chainId: z.union([z.number().int().nonnegative(), z.string().regex(/^\d+$/)]),
	protocolAddress: z.string(),
	label: z.string().optional(),
	adapter: z.discriminatedUnion('type', [staticAdapterSchema, abiGetterAdapterSchema]),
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

const configSchema = z.object({
	schedule: z.string(),
	verifyFeeds: z.boolean().optional(),
	evm: z.object({
		chainSelectorName: z.string(),
		isTestnet: z.boolean(),
		reportReceiverAddress: addressSchema,
		gasLimit: z.string(),
	}),
	targets: z.array(targetSchema).min(1),
})

type Config = z.infer<typeof configSchema>
type Finding = z.infer<typeof findingSchema>
type ReportStatus = 'UNKNOWN' | 'COMPLIANT' | 'NON_COMPLIANT'
type TargetRunStats = {
	discoveredCandidates: number
	verifiedFeeds: number
	skippedNonFeeds: number
	nonCompliantFeeds: number
	submittedTxHashes: string[]
	skippedDuplicateReports: number
}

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

const createAggregatorVerifierClient = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
): AggregatorReadClient => {
	return {
		readContract: ({ address, abi, functionName }) => {
			const callData = encodeFunctionData({
				abi,
				functionName,
			})

			const response = evmClient.callContract(runtime, {
				call: encodeCallMsg({
					from: zeroAddress,
					to: address,
					data: callData,
				}),
				blockNumber: LATEST_BLOCK_NUMBER,
			})

			return decodeFunctionResult({
				abi,
				functionName,
				data: bytesToHex(response.result().data),
			})
		},
	}
}

const submitFinding = (
	runtime: Runtime<Config>,
	evmClient: EVMClient,
	config: Config,
	finding: Finding,
	index: number,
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
	runtime.log(
		`Submitted finding ${index} status=${finding.status} protocol=${finding.protocolAddress} oracleRef=${oracleRef} txHash=${txHash}`,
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

const hasMatchingNonCompliantReport = (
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
			existingStatus === 'NON_COMPLIANT' && existingReason === (finding.reason as string)

		if (isDuplicate) {
			runtime.log(
				`Skipping duplicate NON_COMPLIANT report protocol=${finding.protocolAddress} oracleRef=${oracleRef} reason=${existingReason}`,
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

const onCronTrigger = async (runtime: Runtime<Config>, payload: CronPayload): Promise<string> => {
	if (!payload.scheduledExecutionTime) {
		throw new Error('Scheduled execution time is required')
	}

	const network = getNetwork({
		chainFamily: 'evm',
		chainSelectorName: runtime.config.evm.chainSelectorName,
		isTestnet: runtime.config.evm.isTestnet,
	})

	if (!network) {
		throw new Error(
			`Network not found for chain selector name: ${runtime.config.evm.chainSelectorName}`,
		)
	}

	const evmClient = new EVMClient(network.chainSelector.selector)
	const hasAbiGetterTarget = runtime.config.targets.some(
		(target) => target.adapter.type === 'abi-getter',
	)
	let discoverAbiGetterFeeds: ((protocolAddress: Address) => string[]) | undefined

	if (hasAbiGetterTarget) {
		discoverAbiGetterFeeds = (protocolAddress: Address): string[] =>
			discoverAbiGetterFeedAddresses(protocolAddress, {
				log: (message: string) => runtime.log(message),
				runtime,
				evmClient,
			})
	}

	const discoveredFeeds = scanTargets(runtime.config, {
		log: (message: string) => runtime.log(message),
		discoverAbiGetterFeeds,
	})

	const verifierClient = createAggregatorVerifierClient(runtime, evmClient)
	const shouldVerifyFeeds = runtime.config.verifyFeeds ?? true
	const registryAddress = resolveRegistryAddress(runtime, evmClient)
	const targetStats: TargetRunStats[] = runtime.config.targets.map(() => ({
		discoveredCandidates: 0,
		verifiedFeeds: 0,
		skippedNonFeeds: 0,
		nonCompliantFeeds: 0,
		submittedTxHashes: [],
		skippedDuplicateReports: 0,
	}))

	let compliantCount = 0
	let unknownCount = 0

	for (const [index, discoveredFeed] of discoveredFeeds.entries()) {
		const stats = targetStats[discoveredFeed.targetIndex]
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
		} else {
			runtime.log(
				`feedVerification bypassed protocolAddress=${discoveredFeed.protocolAddress} candidateAddress=${discoveredFeed.feedAddress} reason=verifyFeeds=false`,
			)
		}

		if (stats) {
			stats.verifiedFeeds += 1
		}

		const statusResult = getFeedStatus(discoveredFeed.chainId, discoveredFeed.feedAddress)
		if (statusResult.status === 'COMPLIANT') {
			compliantCount += 1
			continue
		}

		if (statusResult.status === 'UNKNOWN') {
			unknownCount += 1
			continue
		}

		if (stats) {
			stats.nonCompliantFeeds += 1
		}

		const finding: Finding = {
			protocolAddress: discoveredFeed.protocolAddress,
			feedAddress: discoveredFeed.feedAddress,
			status: 'NON_COMPLIANT',
			reason: statusResult.reason,
		}

		if (registryAddress && hasMatchingNonCompliantReport(runtime, evmClient, registryAddress, finding)) {
			if (stats) {
				stats.skippedDuplicateReports += 1
			}
			continue
		}

		const txHash = submitFinding(runtime, evmClient, runtime.config, finding, index)
		if (stats) {
			stats.submittedTxHashes.push(txHash)
		}
	}

	for (const [index, target] of runtime.config.targets.entries()) {
		const stats = targetStats[index]
		runtime.log(
			`targetIndex=${index} label=${target.label || '-'} protocol=${target.protocolAddress} discoveredCandidates=${stats.discoveredCandidates} verifiedFeeds=${stats.verifiedFeeds} skippedNonFeeds=${stats.skippedNonFeeds} nonCompliant=${stats.nonCompliantFeeds} txHashes=[${stats.submittedTxHashes.join(',')}]`,
		)
	}

	runtime.log(
		`statusSummary discoveredCandidates=${discoveredFeeds.length} verifiedFeeds=${targetStats.reduce((sum, stats) => sum + stats.verifiedFeeds, 0)} skippedNonFeeds=${targetStats.reduce((sum, stats) => sum + stats.skippedNonFeeds, 0)} nonCompliant=${targetStats.reduce((sum, stats) => sum + stats.nonCompliantFeeds, 0)} compliant=${compliantCount} unknown=${unknownCount} submitted=${targetStats.reduce((sum, stats) => sum + stats.submittedTxHashes.length, 0)}`,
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

	return [
		handler(
			cronTrigger.trigger({
				schedule: config.schedule,
			}),
			onCronTrigger,
		),
	]
}

export async function main() {
	const runner = await Runner.newRunner<Config>({
		configSchema,
	})
	await runner.run(initWorkflow)
}

import {
	bytesToHex,
	type CronPayload,
	CronCapability,
	EVMClient,
	getNetwork,
	handler,
	hexToBase64,
	Runner,
	type Runtime,
	TxStatus,
} from '@chainlink/cre-sdk'
import { type Address, encodeFunctionData, isAddress, padHex, type Hex } from 'viem'
import { z } from 'zod'
import { OracleRegistry } from '../contracts/abi'

const addressSchema = z.string().refine((value) => isAddress(value), {
	message: 'Invalid address',
})

const bytes32Schema = z.string().regex(/^0x[a-fA-F0-9]{64}$/, 'Invalid bytes32 value')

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
	evm: z.object({
		chainSelectorName: z.string(),
		isTestnet: z.boolean(),
		reportReceiverAddress: addressSchema,
		gasLimit: z.string(),
	}),
	findings: z.array(findingSchema).min(1),
})

type Config = z.infer<typeof configSchema>
type Finding = z.infer<typeof findingSchema>

const feedAddressToOracleRef = (feedAddress: Address): Hex => {
	return padHex(feedAddress as Hex, { size: 32 })
}

const resolveOracleRef = (finding: Finding): Hex => {
	if (finding.oracleRef) {
		return finding.oracleRef as Hex
	}

	return feedAddressToOracleRef(finding.feedAddress as Address)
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

const onCronTrigger = (runtime: Runtime<Config>, payload: CronPayload): string => {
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
	const txHashes = runtime.config.findings.map((finding, index) =>
		submitFinding(runtime, evmClient, runtime.config, finding, index),
	)

	return JSON.stringify({ findings: runtime.config.findings.length, txHashes })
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

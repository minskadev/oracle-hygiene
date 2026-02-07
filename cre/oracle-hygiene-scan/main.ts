import {
	type CronPayload,
	CronCapability,
	EVMClient,
	getNetwork,
	handler,
	Runner,
	type Runtime,
} from '@chainlink/cre-sdk'
import { type Address, isAddress } from 'viem'
import { z } from 'zod'
import { discoverAbiGetterFeedAddresses } from './discovery/abiGetter'
import { scanTargets } from './scan'

const addressSchema = z.string().refine((value) => isAddress(value), {
	message: 'Invalid address',
})

const staticAdapterSchema = z.object({
	type: z.literal('static'),
	feeds: z.array(z.string()).min(1),
})

const abiGetterAdapterSchema = z.object({
	type: z.literal('abi-getter'),
})

const targetSchema = z.object({
	chainId: z.number().int().nonnegative(),
	protocolAddress: z.string(),
	label: z.string().optional(),
	adapter: z.discriminatedUnion('type', [staticAdapterSchema, abiGetterAdapterSchema]),
})

const configSchema = z.object({
	schedule: z.string(),
	evm: z.object({
		chainSelectorName: z.string(),
		isTestnet: z.boolean(),
		reportReceiverAddress: addressSchema,
		gasLimit: z.string(),
	}),
	targets: z.array(targetSchema).min(1),
})

type Config = z.infer<typeof configSchema>

const onCronTrigger = (runtime: Runtime<Config>, payload: CronPayload): string => {
	if (!payload.scheduledExecutionTime) {
		throw new Error('Scheduled execution time is required')
	}

	const hasAbiGetterTarget = runtime.config.targets.some(
		(target) => target.adapter.type === 'abi-getter',
	)
	let discoverAbiGetterFeeds: ((protocolAddress: Address) => string[]) | undefined

	if (hasAbiGetterTarget) {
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
		discoverAbiGetterFeeds = (protocolAddress: Address): string[] =>
			discoverAbiGetterFeedAddresses(protocolAddress, {
				log: runtime.log,
				runtime,
				evmClient,
			})
	}

	const discoveredFeeds = scanTargets(runtime.config, {
		log: runtime.log,
		discoverAbiGetterFeeds,
	})

	return JSON.stringify({ discoveredFeeds })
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

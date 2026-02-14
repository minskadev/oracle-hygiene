import { describe, expect, test } from 'bun:test'
import { getAddress } from 'viem'
import { createAbiGetterAdapter } from './adapters/abiGetterAdapter'
import { createDemoProtocolAdapter } from './adapters/demoProtocolAdapter'
import { createStaticAdapter } from './adapters/staticAdapter'
import type { DiscoveryReadClient, DiscoveryReadParams } from './adapters/types'
import { scanTargets } from '../scan'

const PROTOCOL = getAddress('0x1111111111111111111111111111111111111111')
const FEED_A = getAddress('0x2222222222222222222222222222222222222222')
const FEED_B = getAddress('0x3333333333333333333333333333333333333333')
const FEED_C = getAddress('0x4444444444444444444444444444444444444444')

const makeReadClient = (
	readContract: (params: DiscoveryReadParams) => Promise<unknown> | unknown,
): DiscoveryReadClient => ({
	readContract,
})

describe('discovery adapters', () => {
	test('abi-getter returns address when getter exists', async () => {
		const logs: string[] = []
		const adapter = createAbiGetterAdapter({
			log: (line) => logs.push(line),
		})
		const client = makeReadClient(({ functionName }) => {
			if (functionName === 'priceFeed') {
				return FEED_A
			}

			throw new Error('execution reverted')
		})

		const discovered = await adapter.discover(client, PROTOCOL, {
			chainSelector: '31337',
			label: 'abi-getter-test',
		})

		expect(discovered).toEqual([FEED_A])
		expect(
			logs.some((line) =>
				line.includes(
					`discoveryAdapter summary adapter=abi-getter protocol=${PROTOCOL} chainSelector=31337 label=abi-getter-test candidates=1`,
				),
			),
		).toBe(true)
	})

	test('abi-getter list-pattern respects max feed cap', async () => {
		const listIndices: bigint[] = []
		const adapter = createAbiGetterAdapter({
			log: () => {},
			maxFeeds: 2,
		})
		const client = makeReadClient(({ functionName, args }) => {
			if (functionName === 'feedCount') {
				return 5n
			}

			if (functionName === 'feeds') {
				const index = args?.[0] as bigint
				listIndices.push(index)

				if (index === 0n) {
					return FEED_A
				}
				if (index === 1n) {
					return FEED_B
				}
				if (index === 2n) {
					return FEED_C
				}
			}

			throw new Error('execution reverted')
		})

		const discovered = await adapter.discover(client, PROTOCOL, {
			chainSelector: '31337',
		})

		expect(discovered).toEqual([FEED_A, FEED_B])
		expect(listIndices).toEqual([0n, 1n])
	})

	test('static adapter skips invalid addresses and returns valid addresses', async () => {
		const logs: string[] = []
		const adapter = createStaticAdapter({
			feeds: [FEED_A, 'not-an-address', FEED_B],
			log: (line) => logs.push(line),
		})

		const discovered = await adapter.discover(undefined, PROTOCOL, {
			chainSelector: '31337',
			label: 'static-test',
		})

		expect(discovered).toEqual([FEED_A, FEED_B])
		expect(logs.some((line) => line.includes('skippedInvalidFeed=not-an-address'))).toBe(true)
	})

	test('protocol demo adapter returns expected addresses', async () => {
		const adapter = createDemoProtocolAdapter({
			log: () => {},
		})
		const client = makeReadClient(({ functionName, args }) => {
			if (functionName === 'getFeedCount') {
				return 2n
			}

			if (functionName === 'getFeedAtIndex') {
				const index = args?.[0] as bigint
				return index === 0n ? FEED_B : FEED_C
			}

			throw new Error('method not found')
		})

		const discovered = await adapter.discover(client, PROTOCOL, {
			chainSelector: '31337',
			label: 'demo-adapter-test',
		})

		expect(discovered).toEqual([FEED_B, FEED_C])
	})
})

describe('scanTargets integration', () => {
	test('normalizes addresses, dedupes pairs, and wires adapter selection', async () => {
		const logs: string[] = []
		const abiGetterProtocol = getAddress('0x5555555555555555555555555555555555555555')
		const demoProtocol = getAddress('0x6666666666666666666666666666666666666666')
		const client = makeReadClient(({ address, functionName, args }) => {
			if (address === abiGetterProtocol && functionName === 'priceFeed') {
				return FEED_A
			}

			if (address === demoProtocol && functionName === 'getFeedCount') {
				return 2n
			}

			if (address === demoProtocol && functionName === 'getFeedAtIndex') {
				const index = args?.[0] as bigint
				return index === 0n ? FEED_B : FEED_C
			}

			throw new Error('execution reverted')
		})

		const discovered = await scanTargets(
			{
				targets: [
					{
						chainId: 31337,
						protocolAddress: PROTOCOL,
						label: 'static-target',
						adapter: {
							type: 'static',
							feeds: [FEED_A, FEED_A, 'not-an-address'],
						},
					},
					{
						chainId: 31337,
						protocolAddress: abiGetterProtocol,
						label: 'abi-target',
						adapter: {
							type: 'abi-getter',
						},
					},
					{
						chainId: 31337,
						protocolAddress: demoProtocol,
						label: 'demo-target',
						adapter: {
							type: 'protocol',
							name: 'demo',
						},
					},
				],
			},
			{
				log: (line) => logs.push(line),
				readClient: client,
			},
		)

		expect(discovered).toEqual([
			{
				targetIndex: 0,
				chainId: 31337,
				protocolAddress: PROTOCOL,
				feedAddress: FEED_A,
				label: 'static-target',
				adapterType: 'static',
			},
			{
				targetIndex: 1,
				chainId: 31337,
				protocolAddress: abiGetterProtocol,
				feedAddress: FEED_A,
				label: 'abi-target',
				adapterType: 'abi-getter',
			},
			{
				targetIndex: 2,
				chainId: 31337,
				protocolAddress: demoProtocol,
				feedAddress: FEED_B,
				label: 'demo-target',
				adapterType: 'protocol',
			},
			{
				targetIndex: 2,
				chainId: 31337,
				protocolAddress: demoProtocol,
				feedAddress: FEED_C,
				label: 'demo-target',
				adapterType: 'protocol',
			},
		])

		expect(logs.some((line) => line.includes('skippedInvalidFeed=not-an-address'))).toBe(true)
		expect(logs.some((line) => line.includes('scanTargets skipping duplicate pair'))).toBe(true)
		expect(
			logs.some((line) =>
				line.includes(
					`discoveryAdapter summary adapter=abi-getter protocol=${abiGetterProtocol}`,
				),
			),
		).toBe(true)
		expect(
			logs.some((line) =>
				line.includes(
					`discoveryAdapter summary adapter=protocol:demo protocol=${demoProtocol}`,
				),
			),
		).toBe(true)
	})

	test('handles missing client for onchain adapters safely', async () => {
		const discovered = await scanTargets({
			targets: [
				{
					chainId: 31337,
					protocolAddress: getAddress('0x7777777777777777777777777777777777777777'),
					adapter: {
						type: 'abi-getter',
					},
				},
				{
					chainId: 31337,
					protocolAddress: getAddress('0x8888888888888888888888888888888888888888'),
					adapter: {
						type: 'protocol',
						name: 'demo',
					},
				},
			],
		})

		expect(discovered).toEqual([])
	})
})

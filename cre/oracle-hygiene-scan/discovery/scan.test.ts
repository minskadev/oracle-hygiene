import { describe, expect, test } from 'bun:test'
import { getAddress, type Address } from 'viem'
import { discoverAbiGetterFeedAddresses } from './abiGetter'
import { scanTargets } from '../scan'

describe('scanTargets discovery', () => {
	test('static adapter emits expected feeds', () => {
		const discovered = scanTargets({
			targets: [
				{
					chainId: 31337,
					protocolAddress: '0x1111111111111111111111111111111111111111',
					label: 'static-example',
					adapter: {
						type: 'static',
						feeds: [
							'0x2222222222222222222222222222222222222222',
							'0x3333333333333333333333333333333333333333',
						],
					},
				},
			],
		})

		expect(discovered).toEqual([
			{
				targetIndex: 0,
				chainId: 31337,
				protocolAddress: getAddress('0x1111111111111111111111111111111111111111'),
				feedAddress: getAddress('0x2222222222222222222222222222222222222222'),
				label: 'static-example',
				adapterType: 'static',
			},
			{
				targetIndex: 0,
				chainId: 31337,
				protocolAddress: getAddress('0x1111111111111111111111111111111111111111'),
				feedAddress: getAddress('0x3333333333333333333333333333333333333333'),
				label: 'static-example',
				adapterType: 'static',
			},
		])
	})

	test('abi-getter returns [] safely when getters are missing/revert', () => {
		const logs: string[] = []
		const discovered = scanTargets(
			{
				targets: [
					{
						chainId: 31337,
						protocolAddress: '0x4444444444444444444444444444444444444444',
						adapter: {
							type: 'abi-getter',
						},
					},
				],
			},
			{
				log: (line) => logs.push(line),
				discoverAbiGetterFeeds: (protocolAddress: Address) =>
					discoverAbiGetterFeedAddresses(protocolAddress, {
						log: (line) => logs.push(line),
						callGetter: () => {
							throw new Error('execution reverted')
						},
					}),
			},
		)

		expect(discovered).toEqual([])
		expect(
			logs.some((line) =>
				line.includes('abi-getter protocol=0x4444444444444444444444444444444444444444 found no feed getter result'),
			),
		).toBe(true)
	})

	test('invalid addresses are skipped and duplicates are removed', () => {
		const logs: string[] = []
		const discovered = scanTargets(
			{
				targets: [
					{
						chainId: 31337,
						protocolAddress: '0x5555555555555555555555555555555555555555',
						adapter: {
							type: 'static',
							feeds: [
								'0x6666666666666666666666666666666666666666',
								'0x6666666666666666666666666666666666666666',
								'not-an-address',
							],
						},
					},
					{
						chainId: 31337,
						protocolAddress: 'not-a-protocol-address',
						adapter: {
							type: 'static',
							feeds: ['0x7777777777777777777777777777777777777777'],
						},
					},
				],
			},
			{
				log: (line) => logs.push(line),
			},
		)

		expect(discovered).toEqual([
			{
				targetIndex: 0,
				chainId: 31337,
				protocolAddress: getAddress('0x5555555555555555555555555555555555555555'),
				feedAddress: getAddress('0x6666666666666666666666666666666666666666'),
				label: undefined,
				adapterType: 'static',
			},
		])
		expect(logs.some((line) => line.includes('skipping invalid feedAddress: not-an-address'))).toBe(
			true,
		)
		expect(logs.some((line) => line.includes('skipping duplicate pair'))).toBe(true)
		expect(
			logs.some((line) =>
				line.includes('skipping invalid protocolAddress: not-a-protocol-address'),
			),
		).toBe(true)
	})
})

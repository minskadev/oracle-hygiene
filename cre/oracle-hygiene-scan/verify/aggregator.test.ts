import { describe, expect, test } from 'bun:test'
import { getAddress } from 'viem'
import { isChainlinkAggregator, type AggregatorReadClient } from './aggregator'

const CANDIDATE = getAddress('0x1234567890123456789012345678901234567890')

describe('isChainlinkAggregator', () => {
	test('returns ok=false when decimals() reverts', async () => {
		let callCount = 0
		const publicClient: AggregatorReadClient = {
			readContract: async ({ functionName }) => {
				callCount += 1
				expect(functionName).toBe('decimals')
				throw new Error('execution reverted')
			},
		}

		const result = await isChainlinkAggregator(publicClient, CANDIDATE)

		expect(result.ok).toBe(false)
		expect(result.reason).toBe('decimals reverted')
		expect(callCount).toBe(2)
	})

	test('returns ok=false when decimals() succeeds but latestRoundData() fails', async () => {
		const publicClient: AggregatorReadClient = {
			readContract: async ({ functionName }) => {
				if (functionName === 'decimals') {
					return 8
				}

				throw new Error('latest call execution reverted')
			},
		}

		const result = await isChainlinkAggregator(publicClient, CANDIDATE)

		expect(result.ok).toBe(false)
		expect(result.reason).toBe('latestRoundData reverted')
	})

	test('returns ok=true when both calls succeed with sane values', async () => {
		const publicClient: AggregatorReadClient = {
			readContract: async ({ functionName }) => {
				if (functionName === 'decimals') {
					return 8
				}

				return [17n, 1800n, 1700000000n, 1700000012n, 17n]
			},
		}

		const result = await isChainlinkAggregator(publicClient, CANDIDATE)

		expect(result).toEqual({
			ok: true,
			latestRoundData: {
				roundId: 17n,
				updatedAt: 1700000012n,
				answeredInRound: 17n,
			},
		})
	})
})

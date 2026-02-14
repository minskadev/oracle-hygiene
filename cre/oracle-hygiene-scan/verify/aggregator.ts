import type { Address } from 'viem'

const CALL_TIMEOUT_MS = 4_000
const MAX_ATTEMPTS = 2
const RETRY_BACKOFF_MS = [200, 500]

export const aggregatorV3InterfaceAbi = [
	{
		type: 'function',
		name: 'decimals',
		stateMutability: 'view',
		inputs: [],
		outputs: [{ name: '', type: 'uint8' }],
	},
	{
		type: 'function',
		name: 'latestRoundData',
		stateMutability: 'view',
		inputs: [],
		outputs: [
			{ name: 'roundId', type: 'uint80' },
			{ name: 'answer', type: 'int256' },
			{ name: 'startedAt', type: 'uint256' },
			{ name: 'updatedAt', type: 'uint256' },
			{ name: 'answeredInRound', type: 'uint80' },
		],
	},
] as const

type AggregatorFunctionName = 'decimals' | 'latestRoundData'

type AggregatorReadParams = {
	address: Address
	abi: typeof aggregatorV3InterfaceAbi
	functionName: AggregatorFunctionName
}

export type AggregatorReadClient = {
	readContract: (params: AggregatorReadParams) => Promise<unknown> | unknown
}

type VerificationResult = {
	ok: false
	reason: string
}

export type LatestRoundDataResult = {
	roundId: bigint
	updatedAt: bigint
	answeredInRound: bigint
}

type SuccessfulVerificationResult = {
	ok: true
	latestRoundData: LatestRoundDataResult
}

const sleep = async (ms: number): Promise<void> => {
	await new Promise((resolve) => setTimeout(resolve, ms))
}

const toErrorMessage = (error: unknown): string => {
	if (error instanceof Error && error.message.length > 0) {
		return error.message
	}

	return String(error)
}

const withTimeout = async <T>(
	operation: () => Promise<T>,
	timeoutMs: number,
	timeoutMessage: string,
): Promise<T> => {
	return await new Promise<T>((resolve, reject) => {
		let settled = false
		const timer = setTimeout(() => {
			if (settled) {
				return
			}

			settled = true
			reject(new Error(timeoutMessage))
		}, timeoutMs)

		operation()
			.then((value) => {
				if (settled) {
					return
				}

				settled = true
				clearTimeout(timer)
				resolve(value)
			})
			.catch((error: unknown) => {
				if (settled) {
					return
				}

				settled = true
				clearTimeout(timer)
				reject(error)
			})
	})
}

const toFailureReason = (functionName: AggregatorFunctionName, error: unknown): string => {
	const message = toErrorMessage(error)
	const normalized = message.toLowerCase()

	if (normalized.includes('timeout')) {
		return `${functionName} timeout`
	}

	if (normalized.includes('revert')) {
		return `${functionName} reverted`
	}

	return `${functionName} failed: ${message}`
}

const runReadContractWithRetry = async (
	publicClient: AggregatorReadClient,
	candidateAddress: Address,
	functionName: AggregatorFunctionName,
): Promise<{ ok: true; value: unknown } | { ok: false; reason: string }> => {
	let latestError: unknown

	for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt += 1) {
		try {
			const value = await withTimeout(
				() =>
					Promise.resolve(
						publicClient.readContract({
							address: candidateAddress,
							abi: aggregatorV3InterfaceAbi,
							functionName,
						}),
					),
				CALL_TIMEOUT_MS,
				`${functionName} timeout`,
			)

			return {
				ok: true,
				value,
			}
		} catch (error) {
			latestError = error
			if (attempt < MAX_ATTEMPTS - 1) {
				const backoffMs = RETRY_BACKOFF_MS[Math.min(attempt, RETRY_BACKOFF_MS.length - 1)]
				await sleep(backoffMs)
			}
		}
	}

	return {
		ok: false,
		reason: toFailureReason(functionName, latestError),
	}
}

const toNumber = (value: unknown): number | undefined => {
	if (typeof value === 'number' && Number.isInteger(value)) {
		return value
	}

	if (typeof value === 'bigint') {
		return Number(value)
	}

	if (typeof value === 'string' && /^-?\d+$/.test(value)) {
		return Number(value)
	}

	return undefined
}

const toBigInt = (value: unknown): bigint | undefined => {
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

const parseLatestRoundData = (value: unknown): LatestRoundDataResult | undefined => {
	if (!Array.isArray(value) || value.length < 5) {
		return undefined
	}

	const roundId = toBigInt(value[0])
	const updatedAt = toBigInt(value[3])
	const answeredInRound = toBigInt(value[4])

	if (roundId === undefined || updatedAt === undefined || answeredInRound === undefined) {
		return undefined
	}

	return {
		roundId,
		updatedAt,
		answeredInRound,
	}
}

export const isChainlinkAggregator = async (
	publicClient: AggregatorReadClient,
	candidateAddress: Address,
): Promise<VerificationResult | SuccessfulVerificationResult> => {
	const decimalsResult = await runReadContractWithRetry(publicClient, candidateAddress, 'decimals')
	if (!decimalsResult.ok) {
		return decimalsResult
	}

	const decimalsValue = toNumber(decimalsResult.value)
	if (
		decimalsValue === undefined ||
		!Number.isInteger(decimalsValue) ||
		decimalsValue < 0 ||
		decimalsValue > 36
	) {
		return {
			ok: false,
			reason: `Unexpected decimals: ${String(decimalsResult.value)}`,
		}
	}

	const latestRoundDataResult = await runReadContractWithRetry(
		publicClient,
		candidateAddress,
		'latestRoundData',
	)
	if (!latestRoundDataResult.ok) {
		return latestRoundDataResult
	}

	const latestRoundData = parseLatestRoundData(latestRoundDataResult.value)
	if (!latestRoundData) {
		return {
			ok: false,
			reason: 'latestRoundData returned unexpected shape',
		}
	}

	if (latestRoundData.updatedAt <= 0n) {
		return {
			ok: false,
			reason: 'latestRoundData updatedAt is zero',
		}
	}

	if (latestRoundData.answeredInRound < latestRoundData.roundId) {
		return {
			ok: false,
			reason: `latestRoundData answeredInRound ${latestRoundData.answeredInRound} < roundId ${latestRoundData.roundId}`,
		}
	}

	return {
		ok: true,
		latestRoundData,
	}
}

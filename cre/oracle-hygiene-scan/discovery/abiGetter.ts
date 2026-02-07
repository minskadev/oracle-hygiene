import {
	bytesToHex,
	type EVMClient,
	encodeCallMsg,
	LAST_FINALIZED_BLOCK_NUMBER,
	type Runtime,
} from '@chainlink/cre-sdk'
import { decodeFunctionResult, encodeFunctionData, type Abi, type Address, zeroAddress } from 'viem'
import { ABI_GETTER_FUNCTIONS, type AbiGetterFunction } from './types'

type LogFn = (message: string) => void
type AbiGetterCall = (protocolAddress: Address, getterName: AbiGetterFunction) => string

export type AbiGetterDeps = {
	log: LogFn
	callGetter?: AbiGetterCall
	runtime?: Runtime<unknown>
	evmClient?: EVMClient
}

const getterAbi = (getterName: AbiGetterFunction): Abi => [
	{
		type: 'function',
		name: getterName,
		stateMutability: 'view',
		inputs: [],
		outputs: [{ name: '', type: 'address' }],
	},
]

const toErrorMessage = (error: unknown): string => {
	if (error instanceof Error && error.message.length > 0) {
		return error.message
	}

	return String(error)
}

const createOnchainCaller = (deps: AbiGetterDeps): AbiGetterCall | undefined => {
	if (deps.callGetter) {
		return deps.callGetter
	}

	if (!deps.runtime || !deps.evmClient) {
		return undefined
	}

	const runtime = deps.runtime
	const evmClient = deps.evmClient

	return (protocolAddress: Address, getterName: AbiGetterFunction): string => {
		const abi = getterAbi(getterName)
		const callData = encodeFunctionData({
			abi,
			functionName: getterName,
		})

		const response = evmClient.callContract(runtime as Runtime<unknown>, {
			call: encodeCallMsg({
				from: zeroAddress,
				to: protocolAddress,
				data: callData,
			}),
			blockNumber: LAST_FINALIZED_BLOCK_NUMBER,
		})
		const decoded = decodeFunctionResult({
			abi,
			functionName: getterName,
			data: bytesToHex(response.result().data),
		})

		return decoded as Address
	}
}

export const discoverAbiGetterFeedAddresses = (
	protocolAddress: Address,
	deps: AbiGetterDeps,
): string[] => {
	const callGetter = createOnchainCaller(deps)

	if (!callGetter) {
		deps.log(`abi-getter protocol=${protocolAddress} unavailable; returning []`)
		return []
	}

	const discovered: string[] = []

	for (const getterName of ABI_GETTER_FUNCTIONS) {
		try {
			discovered.push(callGetter(protocolAddress, getterName))
		} catch (error) {
			deps.log(
				`abi-getter protocol=${protocolAddress} getter=${getterName} failed: ${toErrorMessage(error)}`,
			)
		}
	}

	if (discovered.length === 0) {
		deps.log(`abi-getter protocol=${protocolAddress} found no feed getter result; returning []`)
	}

	return discovered
}

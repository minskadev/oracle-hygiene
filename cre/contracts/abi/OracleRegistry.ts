export const OracleRegistry = [
	{
		inputs: [
			{ internalType: 'address', name: 'protocol', type: 'address' },
			{ internalType: 'bytes32', name: 'oracleRef', type: 'bytes32' },
		],
		name: 'reportCompliant',
		outputs: [],
		stateMutability: 'nonpayable',
		type: 'function',
	},
	{
		inputs: [
			{ internalType: 'address', name: 'protocol', type: 'address' },
			{ internalType: 'bytes32', name: 'oracleRef', type: 'bytes32' },
			{ internalType: 'string', name: 'reason', type: 'string' },
		],
		name: 'reportNonCompliant',
		outputs: [],
		stateMutability: 'nonpayable',
		type: 'function',
	},
] as const

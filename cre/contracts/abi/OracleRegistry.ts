export const OracleRegistry = [
	{
		anonymous: false,
		inputs: [
			{ indexed: true, internalType: 'address', name: 'protocol', type: 'address' },
			{ indexed: true, internalType: 'bytes32', name: 'oracleRef', type: 'bytes32' },
			{ indexed: false, internalType: 'uint8', name: 'status', type: 'uint8' },
			{ indexed: true, internalType: 'address', name: 'reporter', type: 'address' },
			{ indexed: false, internalType: 'string', name: 'reason', type: 'string' },
		],
		name: 'OracleStatusUpdated',
		type: 'event',
	},
	{
		inputs: [
			{ internalType: 'address', name: 'protocol', type: 'address' },
			{ internalType: 'bytes32', name: 'oracleRef', type: 'bytes32' },
		],
		name: 'reports',
		outputs: [
			{ internalType: 'uint8', name: 'status', type: 'uint8' },
			{ internalType: 'uint64', name: 'updatedAt', type: 'uint64' },
			{ internalType: 'address', name: 'reporter', type: 'address' },
			{ internalType: 'string', name: 'reason', type: 'string' },
		],
		stateMutability: 'view',
		type: 'function',
	},
	{
		inputs: [{ internalType: 'address', name: 'feed', type: 'address' }],
		name: 'addrToOracleRef',
		outputs: [{ internalType: 'bytes32', name: '', type: 'bytes32' }],
		stateMutability: 'pure',
		type: 'function',
	},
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

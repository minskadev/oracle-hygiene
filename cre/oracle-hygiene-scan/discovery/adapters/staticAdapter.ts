import { getAddress, isAddress, type Address } from 'viem'
import type { DiscoveryContext, ProtocolDiscoveryAdapter } from './types'

type LogFn = (message: string) => void

const ADAPTER_NAME = 'static'

type AdapterDeps = {
	feeds: string[]
	log: LogFn
}

export const createStaticAdapter = (deps: AdapterDeps): ProtocolDiscoveryAdapter => {
	return {
		discover: async (_client, protocolAddress, context: DiscoveryContext): Promise<Address[]> => {
			const candidates: Address[] = []
			for (const feed of deps.feeds) {
				if (!isAddress(feed)) {
					deps.log(
						`discoveryAdapter adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} skippedInvalidFeed=${feed}`,
					)
					continue
				}

				candidates.push(getAddress(feed))
			}

			deps.log(
				`discoveryAdapter summary adapter=${ADAPTER_NAME} protocol=${protocolAddress} chainSelector=${context.chainSelector} label=${context.label || '-'} candidates=${candidates.length}`,
			)
			return candidates
		},
	}
}

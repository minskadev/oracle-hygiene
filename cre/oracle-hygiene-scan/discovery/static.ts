import type { TargetConfig } from './types'

export const discoverStaticFeedAddresses = (target: TargetConfig): string[] => {
	if (target.adapter.type !== 'static') {
		return []
	}

	return target.adapter.feeds
}

import { isAddress } from 'viem'
import { z } from 'zod'
import demoDeprecationOverrides from '../../data/feeds/demoDeprecationOverrides.json'
import type { ChainReference, FeedStatusResult } from './source'

type DeprecationDataSource = 'live' | 'demo_override'

type DeprecatedFeedEntry = {
	chainId: string
	address: string
	reason: string
	source: DeprecationDataSource
}

const DEFAULT_CHAINLINK_DEPRECATIONS_URL = 'https://docs.chain.link/data-feeds/deprecating-feeds'
const DEFAULT_HTTP_TIMEOUT_MS = 4_000
const DEFAULT_CACHE_TTL_MS = 300_000
const FAILURE_CACHE_TTL_MS = 30_000

const deprecatedFeedEntrySchema = z.object({
	chainId: z.string().regex(/^\d+$/),
	address: z.string().refine((value) => isAddress(value, { strict: false }), {
		message: 'Invalid address',
	}),
	reason: z.string().min(1),
	source: z.enum(['live', 'demo_override']),
})

const demoOverrideSchema = z.record(
	z.string().regex(/^\d+$/),
	z.array(
		z.object({
			address: z.string().refine((value) => isAddress(value, { strict: false }), {
				message: 'Invalid address',
			}),
			reason: z.string().min(1),
		}),
	),
)

const chainAliases: Array<{ chainId: string; aliases: string[] }> = [
	{ chainId: '11155111', aliases: ['ethereum sepolia', 'sepolia'] },
	{ chainId: '421614', aliases: ['arbitrum sepolia'] },
	{ chainId: '11155420', aliases: ['optimism sepolia'] },
	{ chainId: '84532', aliases: ['base sepolia'] },
	{ chainId: '1', aliases: ['ethereum mainnet', ' ethereum '] },
	{ chainId: '42161', aliases: ['arbitrum one', 'arbitrum'] },
	{ chainId: '10', aliases: ['optimism mainnet', 'optimism'] },
	{ chainId: '8453', aliases: ['base mainnet', ' base '] },
	{ chainId: '137', aliases: ['polygon mainnet', 'polygon'] },
	{ chainId: '56', aliases: ['bsc mainnet', 'binance smart chain', 'bsc'] },
	{ chainId: '43114', aliases: ['avalanche c-chain', 'avalanche'] },
	{ chainId: '250', aliases: ['fantom'] },
	{ chainId: '100', aliases: ['gnosis'] },
	{ chainId: '42220', aliases: ['celo'] },
]

const demoOverrideEntriesByChain = (() => {
	const parsed = demoOverrideSchema.parse(demoDeprecationOverrides)
	const byChain = new Map<string, Map<string, DeprecatedFeedEntry>>()

	for (const [chainId, entries] of Object.entries(parsed)) {
		const entryMap = new Map<string, DeprecatedFeedEntry>()
		for (const entry of entries) {
			entryMap.set(entry.address.toLowerCase(), {
				chainId,
				address: entry.address.toLowerCase(),
				reason: entry.reason,
				source: 'demo_override',
			})
		}
		byChain.set(chainId, entryMap)
	}

	return byChain
})()

type LiveDeprecationCache = {
	expiresAtMs: number
	entries: DeprecatedFeedEntry[]
}

let liveDeprecationCache: LiveDeprecationCache | null = null

const readEnv = (key: string): string | undefined => {
	if (typeof process === 'undefined' || !process.env) {
		return undefined
	}

	const value = process.env[key]
	if (typeof value !== 'string') {
		return undefined
	}

	const trimmed = value.trim()
	return trimmed.length > 0 ? trimmed : undefined
}

const parseBoolean = (value: string | undefined): boolean | undefined => {
	if (!value) {
		return undefined
	}

	const normalized = value.trim().toLowerCase()
	if (normalized === 'true' || normalized === '1' || normalized === 'yes' || normalized === 'on') {
		return true
	}

	if (normalized === 'false' || normalized === '0' || normalized === 'no' || normalized === 'off') {
		return false
	}

	return undefined
}

const parsePositiveInteger = (value: string | undefined): number | undefined => {
	if (!value) {
		return undefined
	}

	const parsed = Number.parseInt(value, 10)
	if (!Number.isFinite(parsed) || parsed <= 0) {
		return undefined
	}

	return parsed
}

const getDeprecationsUrl = (): string =>
	readEnv('ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_URL') || DEFAULT_CHAINLINK_DEPRECATIONS_URL

const getHttpTimeoutMs = (): number =>
	parsePositiveInteger(readEnv('ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_TIMEOUT_MS')) ||
	DEFAULT_HTTP_TIMEOUT_MS

const getCacheTtlMs = (): number =>
	parsePositiveInteger(readEnv('ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_CACHE_TTL_MS')) ||
	DEFAULT_CACHE_TTL_MS

const liveLookupEnabled = (): boolean =>
	parseBoolean(readEnv('ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_LIVE_ENABLED')) ?? true

const demoOverridesEnabled = (): boolean =>
	parseBoolean(readEnv('ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED')) ?? false

type HttpFeedStatusOptions = {
	demoDeprecationOverridesEnabled?: boolean
}

const resolveDemoOverridesEnabled = (options: HttpFeedStatusOptions): boolean => {
	if (typeof options.demoDeprecationOverridesEnabled === 'boolean') {
		return options.demoDeprecationOverridesEnabled
	}
	return demoOverridesEnabled()
}

const normalizeChainReference = (chainReference: ChainReference): string =>
	String(chainReference).trim()

const normalizeWhitespace = (value: string): string => value.replace(/[ \t]+/g, ' ').trim()

const decodeHtmlEntities = (value: string): string => {
	return value
		.replace(/&nbsp;|&#160;/gi, ' ')
		.replace(/&amp;/gi, '&')
		.replace(/&quot;/gi, '"')
		.replace(/&#39;|&apos;/gi, "'")
		.replace(/&lt;/gi, '<')
		.replace(/&gt;/gi, '>')
}

const htmlToPlainTextLines = (html: string): string[] => {
	const withoutScripts = html
		.replace(/<script[\s\S]*?<\/script>/gi, ' ')
		.replace(/<style[\s\S]*?<\/style>/gi, ' ')

	const withLineBreaks = withoutScripts.replace(
		/<\/?(?:tr|p|li|h1|h2|h3|h4|h5|h6|br|td|th|table|section|article|div)[^>]*>/gi,
		'\n',
	)

	const withoutTags = withLineBreaks.replace(/<[^>]+>/g, ' ')
	const decoded = decodeHtmlEntities(withoutTags)

	return decoded
		.split('\n')
		.map((line) => normalizeWhitespace(line))
		.filter((line) => line.length > 0)
}

const inferChainIdFromContext = (context: string): string | null => {
	const lower = ` ${context.toLowerCase()} `

	for (const mapping of chainAliases) {
		if (mapping.aliases.some((alias) => lower.includes(alias))) {
			return mapping.chainId
		}
	}

	return null
}

const extractDeprecationDate = (context: string): string | null => {
	const dateMatch = context.match(
		/\b(?:20\d{2}-\d{2}-\d{2}|[A-Z][a-z]{2,8}\s+\d{1,2},\s+20\d{2})\b/,
	)
	if (!dateMatch) {
		return null
	}

	return dateMatch[0]
}

const dedupeAndValidateEntries = (entries: DeprecatedFeedEntry[]): DeprecatedFeedEntry[] => {
	const deduped: DeprecatedFeedEntry[] = []
	const seen = new Set<string>()

	for (const candidate of entries) {
		const parsed = deprecatedFeedEntrySchema.safeParse(candidate)
		if (!parsed.success) {
			continue
		}

		const normalized = {
			...parsed.data,
			address: parsed.data.address.toLowerCase(),
		}
		const dedupeKey = `${normalized.chainId}:${normalized.address}`
		if (seen.has(dedupeKey)) {
			continue
		}

		seen.add(dedupeKey)
		deduped.push(normalized)
	}

	return deduped
}

export const parseChainlinkDeprecatingFeeds = (html: string): DeprecatedFeedEntry[] => {
	const lines = htmlToPlainTextLines(html)
	const joined = lines.join(' ')
	if (/no data feeds are scheduled for deprecation at this time/i.test(joined)) {
		return []
	}

	const entries: DeprecatedFeedEntry[] = []
	for (let lineIndex = 0; lineIndex < lines.length; lineIndex += 1) {
		const line = lines[lineIndex]
		const addresses = line.match(/0x[a-fA-F0-9]{40}/g)
		if (!addresses) {
			continue
		}

		const context = lines.slice(Math.max(0, lineIndex - 4), Math.min(lines.length, lineIndex + 2)).join(' | ')
		const chainId = inferChainIdFromContext(context)
		if (!chainId) {
			continue
		}

		const deprecationDate = extractDeprecationDate(context)
		for (const address of addresses) {
			entries.push({
				chainId,
				address: address.toLowerCase(),
				reason: deprecationDate
					? `Chainlink lists this feed as deprecating on ${deprecationDate}`
					: 'Chainlink lists this feed as deprecating',
				source: 'live',
			})
		}
	}

	return dedupeAndValidateEntries(entries)
}

const fetchChainlinkDeprecationHtml = async (url: string, timeoutMs: number): Promise<string> => {
	let timeoutHandle: ReturnType<typeof setTimeout> | undefined

	try {
		const timeoutPromise = new Promise<never>((_, reject) => {
			timeoutHandle = setTimeout(() => {
				reject(new Error(`Timed out after ${timeoutMs}ms`))
			}, timeoutMs)
		})
		const response = (await Promise.race([
			fetch(url, {
				headers: {
					accept: 'text/html,application/xhtml+xml',
				},
			}),
			timeoutPromise,
		])) as Response
		if (!response.ok) {
			throw new Error(`Unexpected response status ${response.status}`)
		}

		return response.text()
	} finally {
		if (timeoutHandle) {
			clearTimeout(timeoutHandle)
		}
	}
}

const loadLiveDeprecatedEntries = async (): Promise<DeprecatedFeedEntry[]> => {
	if (!liveLookupEnabled()) {
		return []
	}

	const now = Date.now()
	if (liveDeprecationCache && liveDeprecationCache.expiresAtMs > now) {
		return liveDeprecationCache.entries
	}

	const cacheTtlMs = getCacheTtlMs()
	try {
		const html = await fetchChainlinkDeprecationHtml(getDeprecationsUrl(), getHttpTimeoutMs())
		const entries = parseChainlinkDeprecatingFeeds(html)
		liveDeprecationCache = {
			expiresAtMs: now + cacheTtlMs,
			entries,
		}
		return entries
	} catch {
		liveDeprecationCache = {
			expiresAtMs: now + Math.min(cacheTtlMs, FAILURE_CACHE_TTL_MS),
			entries: [],
		}
		return []
	}
}

const toFeedStatusResult = (entry: DeprecatedFeedEntry): FeedStatusResult => {
	return {
		status: 'NON_COMPLIANT',
		code: 'DEPRECATED_FEED',
		reason: `DEPRECATED_FEED: ${entry.reason}`,
		source: entry.source === 'live' ? 'http_live' : 'http_demo_override',
	}
}

export const resetDeprecationHttpCacheForTests = (): void => {
	liveDeprecationCache = null
}

export const getFeedStatusFromHttp = async (
	chainReference: ChainReference,
	feedAddress: string,
	options: HttpFeedStatusOptions = {},
): Promise<FeedStatusResult | null> => {
	if (!isAddress(feedAddress, { strict: false })) {
		return null
	}

	const chainKey = normalizeChainReference(chainReference)
	const normalizedFeedAddress = feedAddress.toLowerCase()

	const liveEntries = await loadLiveDeprecatedEntries()
	const liveMatch = liveEntries.find(
		(entry) => entry.chainId === chainKey && entry.address === normalizedFeedAddress,
	)
	if (liveMatch) {
		return toFeedStatusResult(liveMatch)
	}

	if (!resolveDemoOverridesEnabled(options)) {
		return null
	}

	const overrideEntry = demoOverrideEntriesByChain
		.get(chainKey)
		?.get(normalizedFeedAddress)
	if (!overrideEntry) {
		return null
	}

	return toFeedStatusResult(overrideEntry)
}

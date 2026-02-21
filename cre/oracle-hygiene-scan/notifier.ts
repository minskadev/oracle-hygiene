import {
	bytesToHex,
	type EVMLog,
	hexToBase64,
	HTTPClient,
	type NodeRuntime,
	ok,
	type Runtime,
	text,
} from '@chainlink/cre-sdk'
import { OracleRegistry } from '../contracts/abi'
import { decodeEventLog, encodeEventTopics, getAddress, isAddress, type Address, type Hex } from 'viem'

export const NON_COMPLIANT_STATUS_CODE = 2

const ORACLE_STATUS_UPDATED_EVENT_NAME = 'OracleStatusUpdated'
const GITHUB_API_BASE_URL = 'https://api.github.com'
const DEFAULT_ISSUE_TITLE_PREFIX = '[Oracle Hygiene]'
const DEFAULT_GITHUB_TOKEN_SECRET_ID = 'GITHUB_INCIDENT_TOKEN'

const TESTNET_EXPLORER_TX_BASE_URLS: Record<string, string> = {
	'11155111': 'https://sepolia.etherscan.io/tx/',
}

const NON_EMPTY_STRING = /\S/

export type OracleStatusUpdatedEvent = {
	protocol: Address
	oracleRef: Hex
	status: number
	reporter: Address
	reason: string
}

export type ParsedReason = {
	reasonCode: string
	reasonDetail: string
}

export type GitHubIncidentConfig = {
	enabled?: boolean
	repository?: string
	token?: string
	tokenSecretId?: string
	tokenSecretNamespace?: string
	labels?: string[]
	assignee?: string
	commentOnRepeat?: boolean
	issueTitlePrefix?: string
	routes?: GitHubIncidentRoute[]
}

export type GitHubIncidentRoute = {
	protocolAddress: string
	enabled?: boolean
	repository?: string
	token?: string
	tokenSecretId?: string
	tokenSecretNamespace?: string
	labels?: string[]
	assignee?: string
	commentOnRepeat?: boolean
	issueTitlePrefix?: string
}

type ResolvedGitHubIncidentConfig = {
	repository: string
	token: string
	labels: string[]
	assignee?: string
	commentOnRepeat: boolean
	issueTitlePrefix: string
}

type GitHubIssue = {
	number: number
	html_url: string
}

export type IncidentIssueBodyParams = {
	chainId: string
	chainSelectorName: string
	protocol: Address
	oracleRef: Hex
	feedAddress?: Address
	reporter: Address
	reasonCode: string
	reasonDetail: string
	txHash: Hex
	txUrl?: string
	detectedAt: string
	incidentKey: string
	eventDedupeKey: string
}

export type IncidentNotificationResult = {
	notified: boolean
	channel?: 'github-issues'
	action?: 'created' | 'commented' | 'deduped'
	reason?: string
	errorMessage?: string
	incidentKey?: string
	eventDedupeKey?: string
	issueUrl?: string
}

const getOracleStatusUpdatedEventSignature = (): Hex => {
	const topics = encodeEventTopics({
		abi: OracleRegistry,
		eventName: ORACLE_STATUS_UPDATED_EVENT_NAME,
	})
	const eventSignature = topics[0]

	if (!eventSignature) {
		throw new Error('Failed to compute OracleStatusUpdated event signature')
	}

	return eventSignature as Hex
}

const ORACLE_STATUS_UPDATED_EVENT_SIGNATURE = getOracleStatusUpdatedEventSignature()

export const buildOracleStatusUpdatedLogTriggerConfig = (registryAddress: Address) => ({
	addresses: [hexToBase64(registryAddress)],
	topics: [
		{ values: [hexToBase64(ORACLE_STATUS_UPDATED_EVENT_SIGNATURE)] },
		{ values: [] },
		{ values: [] },
		{ values: [] },
	],
	confidence: 'CONFIDENCE_LEVEL_FINALIZED' as const,
})

export const decodeOracleStatusUpdatedLog = (log: EVMLog): OracleStatusUpdatedEvent | null => {
	try {
		const topics = log.topics.map((topic) => bytesToHex(topic))
		if (topics.length === 0) {
			return null
		}

		const decoded = decodeEventLog({
			abi: OracleRegistry,
			data: bytesToHex(log.data),
			topics: topics as [Hex, ...Hex[]],
			strict: true,
		})

		if (decoded.eventName !== ORACLE_STATUS_UPDATED_EVENT_NAME) {
			return null
		}

		const args = decoded.args as {
			protocol?: Address
			oracleRef?: Hex
			status?: number | bigint
			reporter?: Address
			reason?: string
		}

		if (!args.protocol || !args.oracleRef || args.status === undefined || !args.reporter) {
			return null
		}

		const statusCode = typeof args.status === 'bigint' ? Number(args.status) : args.status

		return {
			protocol: args.protocol,
			oracleRef: args.oracleRef,
			status: statusCode,
			reporter: args.reporter,
			reason: args.reason || '',
		}
	} catch {
		return null
	}
}

export const toNotificationDedupeKey = (chainId: string, txHash: Hex, logIndex: number): string =>
	`${chainId}:${txHash}:${logIndex}`

export class NotificationDedupeCache {
	private readonly seen = new Set<string>()
	private readonly order: string[] = []

	constructor(private readonly maxEntries: number) {}

	remember(dedupeKey: string): boolean {
		if (this.seen.has(dedupeKey)) {
			return false
		}

		this.seen.add(dedupeKey)
		this.order.push(dedupeKey)

		if (this.order.length > this.maxEntries) {
			const oldest = this.order.shift()
			if (oldest) {
				this.seen.delete(oldest)
			}
		}

		return true
	}
}

const parseBoolean = (value: string | undefined): boolean | undefined => {
	if (!value) {
		return undefined
	}

	const normalized = value.trim().toLowerCase()
	if (normalized === '1' || normalized === 'true' || normalized === 'yes' || normalized === 'on') {
		return true
	}

	if (normalized === '0' || normalized === 'false' || normalized === 'no' || normalized === 'off') {
		return false
	}

	return undefined
}

const readEnv = (key: string): string | undefined => {
	if (typeof process === 'undefined' || !process.env) {
		return undefined
	}

	const value = process.env[key]
	if (!value || !NON_EMPTY_STRING.test(value)) {
		return undefined
	}

	return value.trim()
}

const parseCsvList = (value: string | undefined): string[] => {
	if (!value) {
		return []
	}

	return value
		.split(',')
		.map((item) => item.trim())
		.filter((item) => item.length > 0)
}

const normalizeReasonCode = (reasonCode: string): string => {
	const normalized = reasonCode.trim().toUpperCase()
	return normalized.length > 0 ? normalized : 'UNKNOWN_REASON'
}

export const parseReasonCodeAndDetail = (reason: string): ParsedReason => {
	const [head, ...tail] = reason.split(':')
	const reasonCode = normalizeReasonCode(head || '')
	const joinedTail = tail.join(':').trim()

	return {
		reasonCode,
		reasonDetail: joinedTail.length > 0 ? joinedTail : reason.trim() || reasonCode,
	}
}

export const oracleRefToFeedAddress = (oracleRef: Hex): Address | undefined => {
	const match = /^0x0{24}([a-fA-F0-9]{40})$/.exec(oracleRef)
	if (!match) {
		return undefined
	}

	const candidate = `0x${match[1]}`
	if (!isAddress(candidate)) {
		return undefined
	}

	return getAddress(candidate)
}

export const toIncidentKey = (
	chainId: string,
	protocol: Address,
	oracleRef: Hex,
	reasonCode: string,
): string => `${chainId}:${protocol.toLowerCase()}:${oracleRef.toLowerCase()}:${normalizeReasonCode(reasonCode)}`

export const selectGitHubRouteForProtocol = (
	routes: GitHubIncidentRoute[] | undefined,
	protocolAddress: Address,
): GitHubIncidentRoute | undefined => {
	if (!routes || routes.length === 0) {
		return undefined
	}

	const normalizedProtocol = protocolAddress.toLowerCase()
	return routes.find((route) => route.protocolAddress.toLowerCase() === normalizedProtocol)
}

const resolveExplorerTxBaseUrl = (chainId: string, isTestnet: boolean): string | undefined => {
	if (!isTestnet) {
		return undefined
	}

	return TESTNET_EXPLORER_TX_BASE_URLS[chainId]
}

const resolveGitHubConfig = <C>(
	runtime: Runtime<C>,
	config?: GitHubIncidentConfig,
	protocolAddress?: Address,
): ResolvedGitHubIncidentConfig | undefined => {
	const route = protocolAddress ? selectGitHubRouteForProtocol(config?.routes, protocolAddress) : undefined
	const enabledFromEnv = parseBoolean(readEnv('ORACLE_HYGIENE_GITHUB_ENABLED'))
	const repository = route?.repository || config?.repository || readEnv('ORACLE_HYGIENE_GITHUB_REPO')
	const rawToken =
		route?.token ||
		config?.token ||
		readEnv('ORACLE_HYGIENE_GITHUB_TOKEN') ||
		readEnv('GITHUB_TOKEN')
	const tokenSecretId =
		route?.tokenSecretId ||
		config?.tokenSecretId ||
		readEnv('ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID') ||
		DEFAULT_GITHUB_TOKEN_SECRET_ID
	const tokenSecretNamespace =
		route?.tokenSecretNamespace ||
		config?.tokenSecretNamespace ||
		readEnv('ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE')

	let token = rawToken
	if (!token && tokenSecretId) {
		try {
			const secretRequest = tokenSecretNamespace
				? {
						id: tokenSecretId,
						namespace: tokenSecretNamespace,
					}
				: {
						id: tokenSecretId,
					}
			token = runtime
				.getSecret(secretRequest)
				.result().value
		} catch (error) {
			runtime.log(
				`nonCompliantIncident github secret lookup failed id=${tokenSecretId}: ${String(error)}`,
			)
		}
	}

	const enabled = route?.enabled ?? config?.enabled ?? enabledFromEnv ?? Boolean(repository && token)
	if (!enabled) {
		return undefined
	}

	if (!repository) {
		runtime.log(
			'nonCompliantIncident github notifier enabled but repository is missing; set notifications.github.repository or ORACLE_HYGIENE_GITHUB_REPO',
		)
		return undefined
	}

	if (!token) {
		runtime.log(
			'nonCompliantIncident github notifier enabled but token is missing; set notifications.github.token/tokenSecretId or ORACLE_HYGIENE_GITHUB_TOKEN',
		)
		return undefined
	}

	const labels = route?.labels ?? config?.labels ?? parseCsvList(readEnv('ORACLE_HYGIENE_GITHUB_LABELS'))
	const assignee = route?.assignee || config?.assignee || readEnv('ORACLE_HYGIENE_GITHUB_ASSIGNEE')
	const commentOnRepeat =
		route?.commentOnRepeat ??
		config?.commentOnRepeat ??
		parseBoolean(readEnv('ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT')) ??
		true
	const issueTitlePrefix =
		route?.issueTitlePrefix ||
		config?.issueTitlePrefix ||
		readEnv('ORACLE_HYGIENE_GITHUB_ISSUE_TITLE_PREFIX') ||
		DEFAULT_ISSUE_TITLE_PREFIX

	if (!/^[^/\s]+\/[^/\s]+$/.test(repository)) {
		runtime.log(
			`nonCompliantIncident github repository has invalid format: ${repository} (expected owner/repo)`,
		)
		return undefined
	}

	return {
		repository,
		token,
		labels,
		assignee,
		commentOnRepeat,
		issueTitlePrefix,
	}
}

const sendGitHubRequest = <C>(
	runtime: Runtime<C>,
	token: string,
	params: {
		method: 'GET' | 'POST'
		path: string
		query?: string
		body?: unknown
	},
): unknown => {
	const runtimeForHttp = runtime as unknown as NodeRuntime<C>
	const httpClient = new HTTPClient()
	const encodedBody =
		params.body === undefined
			? Buffer.from('', 'utf8').toString('base64')
			: Buffer.from(JSON.stringify(params.body), 'utf8').toString('base64')
	const response = httpClient
		.sendRequest(runtimeForHttp, {
			url: `${GITHUB_API_BASE_URL}${params.path}${params.query ? `?${params.query}` : ''}`,
			method: params.method,
			headers: {
				Accept: 'application/vnd.github+json',
				Authorization: `Bearer ${token}`,
				'User-Agent': 'oracle-hygiene-cre-workflow',
				'X-GitHub-Api-Version': '2022-11-28',
				...(params.body ? { 'Content-Type': 'application/json' } : {}),
			},
			body: encodedBody,
		})
		.result()

	const responseText = text(response)
	if (!ok(response)) {
		throw new Error(
			`github request failed method=${params.method} path=${params.path} status=${response.statusCode} body=${responseText}`,
		)
	}

	if (responseText.length === 0) {
		return undefined
	}

	return JSON.parse(responseText)
}

const findOpenIssueByIncidentKey = <C>(
	runtime: Runtime<C>,
	github: ResolvedGitHubIncidentConfig,
	incidentKey: string,
): GitHubIssue | undefined => {
	const queryValue = `repo:${github.repository} is:issue is:open "Incident Key: ${incidentKey}"`
	const query = `q=${encodeURIComponent(queryValue)}&per_page=1`

	const response = sendGitHubRequest(runtime, github.token, {
		method: 'GET',
		path: '/search/issues',
		query,
	}) as { items?: GitHubIssue[] }

	const candidate = response.items?.[0]
	if (!candidate || typeof candidate.number !== 'number' || typeof candidate.html_url !== 'string') {
		return undefined
	}

	return candidate
}

const splitRepository = (repository: string): { owner: string; repo: string } => {
	const [owner, repo] = repository.split('/')
	if (!owner || !repo) {
		throw new Error(`Invalid GitHub repository format: ${repository}`)
	}

	return { owner, repo }
}

const shortAddress = (address: string): string => `${address.slice(0, 8)}...${address.slice(-4)}`

const buildIssueTitle = (params: {
	issueTitlePrefix: string
	reasonCode: string
	protocol: Address
	chainId: string
}): string =>
	`${params.issueTitlePrefix} NON_COMPLIANT ${params.reasonCode} ${shortAddress(params.protocol)} @ ${params.chainId}`

export const buildIncidentIssueBody = (params: IncidentIssueBodyParams): string => {
	const lines = [
		`## Oracle Hygiene Incident`,
		'',
		'Status: `NON_COMPLIANT`',
		'',
		'### Evidence',
		`- Network/Chain: \`${params.chainSelectorName}\` (\`${params.chainId}\`)`,
		`- Protocol Address: \`${params.protocol}\``,
		`- Oracle Ref: \`${params.oracleRef}\``,
		`- Feed Address: \`${params.feedAddress || 'n/a'}\``,
		`- Reporter: \`${params.reporter}\``,
		`- Reason Code: \`${params.reasonCode}\``,
		`- Reason Detail: ${params.reasonDetail}`,
		`- Tx Hash: \`${params.txHash}\``,
		`- Explorer URL: ${params.txUrl || 'n/a'}`,
		`- Detected At (UTC): \`${params.detectedAt}\``,
		`- Incident Key: \`${params.incidentKey}\``,
		`- Event Dedupe Key: \`${params.eventDedupeKey}\``,
		'',
		'### Response Checklist',
		'- [ ] Confirm issue scope and blast radius',
		'- [ ] Validate oracle/feed remediation plan',
		'- [ ] Execute remediation and collect tx evidence',
		'- [ ] Verify subsequent `COMPLIANT` status event',
	]

	return lines.join('\n')
}

const buildRepeatEventCommentBody = (params: IncidentIssueBodyParams): string => {
	const lines = [
		`Repeated NON_COMPLIANT event detected for active incident key \`${params.incidentKey}\`.`,
		'',
		'### Latest Evidence',
		`- Detected At (UTC): \`${params.detectedAt}\``,
		`- Tx Hash: \`${params.txHash}\``,
		`- Explorer URL: ${params.txUrl || 'n/a'}`,
		`- Reason Code: \`${params.reasonCode}\``,
		`- Reason Detail: ${params.reasonDetail}`,
		`- Event Dedupe Key: \`${params.eventDedupeKey}\``,
	]

	return lines.join('\n')
}

const createIssue = <C>(
	runtime: Runtime<C>,
	github: ResolvedGitHubIncidentConfig,
	params: {
		title: string
		body: string
	},
): GitHubIssue => {
	const { owner, repo } = splitRepository(github.repository)
	const response = sendGitHubRequest(runtime, github.token, {
		method: 'POST',
		path: `/repos/${owner}/${repo}/issues`,
		body: {
			title: params.title,
			body: params.body,
			labels: github.labels.length > 0 ? github.labels : undefined,
			assignees: github.assignee ? [github.assignee] : undefined,
		},
	}) as GitHubIssue

	if (typeof response.number !== 'number' || typeof response.html_url !== 'string') {
		throw new Error('GitHub create issue response missing issue metadata')
	}

	return response
}

const createIssueComment = <C>(
	runtime: Runtime<C>,
	github: ResolvedGitHubIncidentConfig,
	issueNumber: number,
	body: string,
): void => {
	const { owner, repo } = splitRepository(github.repository)
	sendGitHubRequest(runtime, github.token, {
		method: 'POST',
		path: `/repos/${owner}/${repo}/issues/${issueNumber}/comments`,
		body: {
			body,
		},
	})
}

export const notifyNonCompliantIncident = <C>(
	runtime: Runtime<C>,
	params: {
		log: EVMLog
		chainId: string
		chainSelectorName: string
		isTestnet: boolean
		dedupeCache: NotificationDedupeCache
		githubConfig?: GitHubIncidentConfig
	},
): IncidentNotificationResult => {
	if (params.log.removed) {
		return {
			notified: false,
			reason: 'removed-log',
		}
	}

	const decoded = decodeOracleStatusUpdatedLog(params.log)
	if (!decoded) {
		return {
			notified: false,
			reason: 'decode-failed',
		}
	}

	if (decoded.status !== NON_COMPLIANT_STATUS_CODE) {
		return {
			notified: false,
			reason: 'status-not-non-compliant',
		}
	}

	const txHash = bytesToHex(params.log.txHash) as Hex
	const eventDedupeKey = toNotificationDedupeKey(params.chainId, txHash, params.log.index)
	if (!params.dedupeCache.remember(eventDedupeKey)) {
		return {
			notified: false,
			reason: 'duplicate-event',
			eventDedupeKey,
		}
	}

	const github = resolveGitHubConfig(runtime, params.githubConfig, decoded.protocol)
	if (!github) {
		return {
			notified: false,
			reason: 'github-not-configured',
			eventDedupeKey,
		}
	}

	const parsedReason = parseReasonCodeAndDetail(decoded.reason)
	const incidentKey = toIncidentKey(
		params.chainId,
		decoded.protocol,
		decoded.oracleRef,
		parsedReason.reasonCode,
	)
	const txBaseUrl = resolveExplorerTxBaseUrl(params.chainId, params.isTestnet)
	const txUrl = txBaseUrl ? `${txBaseUrl}${txHash}` : undefined
	const issueBodyParams: IncidentIssueBodyParams = {
		chainId: params.chainId,
		chainSelectorName: params.chainSelectorName,
		protocol: decoded.protocol,
		oracleRef: decoded.oracleRef,
		feedAddress: oracleRefToFeedAddress(decoded.oracleRef),
		reporter: decoded.reporter,
		reasonCode: parsedReason.reasonCode,
		reasonDetail: parsedReason.reasonDetail,
		txHash,
		txUrl,
		detectedAt: runtime.now().toISOString(),
		incidentKey,
		eventDedupeKey,
	}

	try {
		const existing = findOpenIssueByIncidentKey(runtime, github, incidentKey)
		if (existing) {
			if (github.commentOnRepeat) {
				createIssueComment(
					runtime,
					github,
					existing.number,
					buildRepeatEventCommentBody(issueBodyParams),
				)
				runtime.log(
					`nonCompliantIncident updated existing issue action=commented issueNumber=${existing.number} incidentKey=${incidentKey}`,
				)

				return {
					notified: true,
					channel: 'github-issues',
					action: 'commented',
					incidentKey,
					eventDedupeKey,
					issueUrl: existing.html_url,
				}
			}

			runtime.log(
				`nonCompliantIncident deduped against existing issue issueNumber=${existing.number} incidentKey=${incidentKey}`,
			)
			return {
				notified: true,
				channel: 'github-issues',
				action: 'deduped',
				incidentKey,
				eventDedupeKey,
				issueUrl: existing.html_url,
			}
		}

		const created = createIssue(runtime, github, {
			title: buildIssueTitle({
				issueTitlePrefix: github.issueTitlePrefix,
				reasonCode: parsedReason.reasonCode,
				protocol: decoded.protocol,
				chainId: params.chainId,
			}),
			body: buildIncidentIssueBody(issueBodyParams),
		})

		runtime.log(
			`nonCompliantIncident created issue issueNumber=${created.number} incidentKey=${incidentKey} issueUrl=${created.html_url}`,
		)

		return {
			notified: true,
			channel: 'github-issues',
			action: 'created',
			incidentKey,
			eventDedupeKey,
			issueUrl: created.html_url,
		}
	} catch (error) {
		const errorMessage = error instanceof Error ? error.message : String(error)
		runtime.log(`nonCompliantIncident GitHub operation failed: ${errorMessage}`)
		return {
			notified: false,
			reason: 'github-api-error',
			errorMessage,
			incidentKey,
			eventDedupeKey,
		}
	}
}

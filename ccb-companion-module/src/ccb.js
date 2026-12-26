// Talks to the Church Community Builder (Pushpay ChMS) v1 API and turns its answers into variables.
// API reference: https://docs.pushpay.io/chms-v1
import { XMLParser } from 'fast-xml-parser'

const parser = new XMLParser({ ignoreAttributes: false, attributeNamePrefix: '@', parseTagValue: false, htmlEntities: true })
const TIMEOUT = 30000

export const UPCOMING = 5

// Only services that read. Services about giving, notes and logins are left out on purpose.
export const lookupServices = [
	'attendance_profile',
	'attendance_profiles',
	'campus_list',
	'campus_profile',
	'church_service_list',
	'event_grouping_list',
	'event_profile',
	'event_profiles',
	'form_detail',
	'form_list',
	'form_responses',
	'group_needs',
	'group_participants',
	'group_profile_from_id',
	'group_profiles',
	'group_search',
	'individual_calendar_listing',
	'individual_profile_from_id',
	'individual_search',
	'process_list',
	'public_calendar_listing',
	'queue_individuals',
	'queue_list',
	'resource_list',
]

export class CCBError extends Error {
	constructor(message, kind = 'failed', retryAfter = 0) {
		super(message)
		this.kind = kind // failed, login, permission, limit, busy
		this.retryAfter = retryAfter
	}
}

const list = (value) => (value === undefined || value === '' ? [] : Array.isArray(value) ? value : [value])

// Accepts "yourchurch", "yourchurch.ccbchurch.com" or a pasted web address. The login is only ever sent to ccbchurch.com.
export function churchName(text) {
	const match = /^(?:https:\/\/)?([a-z0-9][a-z0-9-]*)(?:\.ccbchurch\.com(?:\/.*)?)?$/i.exec((text ?? '').trim())
	return match ? match[1].toLowerCase() : null
}

export function plainText(value) {
	if (Array.isArray(value)) value = value[0]
	if (value !== null && typeof value === 'object') value = value['#text']
	return String(value ?? '')
		.replace(/<(br|\/p|\/div|\/li)\b[^>]*>/gi, ' ')
		.replace(/<\/?[a-z][^>]*>/gi, '')
		.replace(/\s+/g, ' ')
		.trim()
}

export function readResponse(xml) {
	let response
	try {
		response = parser.parse(xml)?.ccb_api?.response
	} catch {
		// Reported below
	}
	if (response === undefined) throw new CCBError("The answer didn't come from Church Community Builder. Check the church address")
	const error = list(response.error ?? response.errors?.error)[0]
	if (error !== undefined) {
		const number = Number(error?.['@number'])
		const kind = { 2: 'login', 3: 'login', 5: 'limit', 110: 'permission', 111: 'permission' }[number] ?? 'failed'
		throw new CCBError(plainText(error) || `Error ${number}`, kind)
	}
	return response || {}
}

export async function request({ church, username, password }, service, parameters = {}, signal) {
	const url = new URL(`https://${church}.ccbchurch.com/api.php`)
	for (const [key, value] of Object.entries(parameters)) url.searchParams.set(key, value)
	url.searchParams.set('srv', service)
	const timeout = AbortSignal.timeout(TIMEOUT)
	let answer, body
	try {
		answer = await fetch(url, {
			headers: { Authorization: 'Basic ' + Buffer.from(`${username}:${password}`).toString('base64') },
			redirect: 'manual',
			signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
		})
		body = await answer.text()
	} catch (error) {
		throw new CCBError(timeout.aborted ? "Church Community Builder didn't answer in time" : `Can't reach Church Community Builder (${error.cause?.code ?? error.message})`)
	}
	if (answer.status === 429) throw new CCBError('Too many requests. Waiting before trying again', 'busy', Number(answer.headers.get('retry-after')) || 60)
	if (answer.status >= 300 && answer.status < 400) throw new CCBError('No API at this address. Check the church address')
	try {
		return readResponse(body)
	} catch (error) {
		if (error.kind !== 'failed' || answer.ok) throw error
		if (answer.status === 401) throw new CCBError('Wrong API username or password', 'login')
		throw new CCBError(`Church Community Builder answered with error ${answer.status}`)
	}
}

// Dates. The API gives the church's local time without a time zone, so it is read as this computer's time.

export function parseDate(date, time = '00:00:00') {
	const [year, month, day] = String(date).split('-').map(Number)
	const [hour, minute, second] = String(time).split(':').map(Number)
	return new Date(year, month - 1, day, hour || 0, minute || 0, second || 0)
}

export function dayString(date, offset = 0) {
	const day = new Date(date.getFullYear(), date.getMonth(), date.getDate() + offset)
	return [day.getFullYear(), String(day.getMonth() + 1).padStart(2, '0'), String(day.getDate()).padStart(2, '0')].join('-')
}

// "Worship, Sunday Service" matches any event with either in its name. Empty matches everything.
export function nameFilter(text) {
	const words = (text ?? '').toLowerCase().split(',').map((word) => word.trim()).filter(Boolean)
	return (name) => words.length === 0 || words.some((word) => name.toLowerCase().includes(word))
}

export function calendarEvents(response, matches = () => true) {
	return list(response.items?.item)
		.map((item) => {
			const start = parseDate(plainText(item.date), plainText(item.start_time))
			let end = parseDate(plainText(item.date), plainText(item.end_time))
			if (end < start) end = parseDate(dayString(start, 1), plainText(item.end_time)) // ends after midnight
			return {
				name: plainText(item.event_name),
				description: plainText(item.event_description),
				location: plainText(item.location),
				group: plainText(item.group_name),
				leader: plainText(item.leader_name),
				start,
				end,
			}
		})
		.filter((event) => !isNaN(event.start) && !isNaN(event.end) && matches(event.name))
		.sort((a, b) => a.start - b.start)
}

// The newest event with attendance. Attendees are only counted: their names are not kept.
export function latestAttendance(response, matches = () => true, now = new Date()) {
	return (
		list(response.events?.event)
			.filter((event) => plainText(event.did_not_meet) !== 'true')
			.map((event) => ({
				name: plainText(event.name),
				start: parseDate(...plainText(event.occurrence).split(' ')),
				topic: plainText(event.topic),
				headCount: plainText(event.head_count),
				attendees: list(event.attendees?.attendee).length,
			}))
			.filter((event) => event.start <= now && matches(event.name))
			.sort((a, b) => b.start - a.start)[0] ?? null
	)
}

export function apiUsage(response) {
	const find = (node, key) => {
		if (node === null || typeof node !== 'object') return undefined
		if (key in node) return plainText(node[key])
		for (const child of Object.values(node)) {
			const found = find(child, key)
			if (found !== undefined) return found
		}
	}
	return { counter: find(response, 'counter') ?? '', limit: find(response, 'daily_limit') ?? '' }
}

// Follows a path such as "events.event.1.name". Numbers count from 1, "last" is the last one, and the first is used if no number is given.
export function findValue(response, path) {
	let node = response
	for (const part of path.split('.').map((part) => part.trim()).filter(Boolean)) {
		if (/^\d+$/.test(part) || part === 'last') node = part === 'last' ? list(node).at(-1) : list(node)[part - 1]
		else node = Array.isArray(node) ? node[0]?.[part] : node?.[part]
		if (node === undefined) throw new CCBError(`Nothing found at "${part}" in "${path}"`)
	}
	if (Array.isArray(node)) node = node[0]
	if (typeof node === 'object' && !('#text' in node)) {
		const names = Object.keys(node).filter((name) => !name.startsWith('@'))
		if (names.length) throw new CCBError(`"${path}" holds more than one value. Add one of: ${names.join(', ')}`)
	}
	return plainText(node)
}

export function lookupParameters(text) {
	const parameters = Object.fromEntries(new URLSearchParams((text ?? '').trim().replace(/^[?&]/, '')))
	delete parameters.srv
	return parameters
}

export const lookupVariable = (name) => 'lookup_' + (name ?? '').trim().toLowerCase().replace(/[^a-z0-9_]+/g, '_')

// Variables

export function countdown(milliseconds) {
	const seconds = Math.max(0, Math.ceil(milliseconds / 1000))
	const days = Math.floor(seconds / 86400)
	const hours = Math.floor((seconds % 86400) / 3600)
	const minutes = Math.floor((seconds % 3600) / 60)
	const two = (number) => String(number).padStart(2, '0')
	if (days) return `${days}d ${hours}h`
	return hours ? `${hours}:${two(minutes)}:${two(seconds % 60)}` : `${minutes}:${two(seconds % 60)}`
}

const formatTime = (date, clock24) => date.toLocaleTimeString('en-US', clock24 ? { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' } : { hour: 'numeric', minute: '2-digit' }).replace(/\s/g, ' ')
const formatDate = (date) => date.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' })

export const currentEvent = (events, now) => events.findLast((event) => event.start <= now && now < event.end) ?? null
export const upcomingEvents = (events, now) => events.filter((event) => event.start > now)

const eventFields = { name: 'name', date: 'date', time: 'start time', end_time: 'end time', location: 'location', group: 'group', leader: 'leader', description: 'description' }

export const variableDefinitions = [
	...Object.entries(eventFields).map(([id, name]) => ({ variableId: `now_${id}`, name: `Event on now: ${name}` })),
	{ variableId: 'now_remaining', name: 'Event on now: time left' },
	...Object.entries(eventFields).map(([id, name]) => ({ variableId: `next_${id}`, name: `Next event: ${name}` })),
	{ variableId: 'next_countdown', name: 'Next event: time until it starts' },
	...Array.from({ length: UPCOMING }, (_, i) => i + 1).flatMap((number) =>
		['name', 'date', 'time', 'location'].map((id) => ({ variableId: `event_${number}_${id}`, name: `Upcoming event ${number}: ${eventFields[id]}` })),
	),
	{ variableId: 'today_count', name: 'Number of events today' },
	{ variableId: 'attendance_name', name: 'Latest attendance: event name' },
	{ variableId: 'attendance_date', name: 'Latest attendance: date' },
	{ variableId: 'attendance_topic', name: 'Latest attendance: topic' },
	{ variableId: 'attendance_head_count', name: 'Latest attendance: head count' },
	{ variableId: 'attendance_attendees', name: 'Latest attendance: number of people marked present' },
	{ variableId: 'last_updated', name: 'When the information was last updated' },
	{ variableId: 'api_calls_today', name: 'API requests used today' },
	{ variableId: 'api_daily_limit', name: 'API requests allowed per day' },
]

export function variableValues({ events = [], attendance = null, usage = {}, updated = null }, now = new Date(), clock24 = false) {
	const describe = (prefix, event) => ({
		[`${prefix}_name`]: event?.name ?? '',
		[`${prefix}_date`]: event ? formatDate(event.start) : '',
		[`${prefix}_time`]: event ? formatTime(event.start, clock24) : '',
		[`${prefix}_end_time`]: event ? formatTime(event.end, clock24) : '',
		[`${prefix}_location`]: event?.location ?? '',
		[`${prefix}_group`]: event?.group ?? '',
		[`${prefix}_leader`]: event?.leader ?? '',
		[`${prefix}_description`]: event?.description ?? '',
	})
	const current = currentEvent(events, now)
	const upcoming = upcomingEvents(events, now)
	const values = {
		...describe('now', current),
		now_remaining: current ? countdown(current.end - now) : '',
		...describe('next', upcoming[0]),
		next_countdown: upcoming[0] ? countdown(upcoming[0].start - now) : '',
		today_count: events.filter((event) => dayString(event.start) === dayString(now)).length,
		attendance_name: attendance?.name ?? '',
		attendance_date: attendance ? formatDate(attendance.start) : '',
		attendance_topic: attendance?.topic ?? '',
		attendance_head_count: attendance?.headCount ?? '',
		attendance_attendees: attendance?.attendees ?? '',
		last_updated: updated ? `${formatDate(updated)} ${formatTime(updated, clock24)}` : '',
		api_calls_today: usage.counter ?? '',
		api_daily_limit: usage.limit ?? '',
	}
	for (let number = 1; number <= UPCOMING; number++) {
		const all = describe(`event_${number}`, upcoming[number - 1])
		for (const id of ['name', 'date', 'time', 'location']) values[`event_${number}_${id}`] = all[`event_${number}_${id}`]
	}
	return values
}

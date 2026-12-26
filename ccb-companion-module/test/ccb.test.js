import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
	apiUsage, calendarEvents, churchName, countdown, dayString, findValue, latestAttendance, lookupParameters, lookupVariable, nameFilter,
	plainText, readResponse, variableDefinitions, variableValues,
} from '../src/ccb.js'

const answer = (content) => readResponse(`<?xml version="1.0" encoding="UTF-8"?>\n<ccb_api><request><parameters/></request><response>${content}</response></ccb_api>`)
const item = (name, date, start, end, more = '') =>
	`<item><date>${date}</date><event_name ccb_id="586">${name}</event_name><event_description></event_description><start_time>${start}</start_time><end_time>${end}</end_time><location></location>${more}</item>`

test('church address', () => {
	for (const text of ['mychurch', ' MyChurch.ccbchurch.com ', 'https://mychurch.ccbchurch.com/goto/login']) assert.equal(churchName(text), 'mychurch')
	for (const text of ['', undefined, 'evil.com', 'mychurch.ccbchurch.com.evil.com', 'http://mychurch.ccbchurch.com', 'evil.com/a.ccbchurch.com', 'a@evil.com']) assert.equal(churchName(text), null)
})

test('errors', () => {
	const failure = (kind, message) => (error) => error.kind === kind && message.test(error.message)
	assert.throws(() => answer('<error number="002" type="Service Permission">Invalid Username or Password.</error>'), failure('login', /^Invalid Username/))
	assert.throws(() => answer('<errors><error number="110" type="x">No access</error></errors>'), failure('permission', /No access/))
	assert.throws(() => answer('<error number="005" type="x">Query limit</error>'), failure('limit', /limit/))
	for (const text of ['', '<html><body>Hello</body></html>', 'not xml <']) assert.throws(() => readResponse(text), failure('failed', /church address/))
})

test('calendar: none, one or many events', () => {
	assert.deepEqual(calendarEvents(answer('<items count="0"/>')), [])
	assert.deepEqual(calendarEvents(answer('')), [])
	const [one] = calendarEvents(answer(`<items count="1">${item('Songs &amp; Prayer &#8217;24', '2026-01-04', '09:00:00', '10:15:00', '<leader_name ccb_id="1">A Leader</leader_name><group_name ccb_id="8">Everyone</group_name>')}</items>`))
	assert.equal(one.name, 'Songs & Prayer ’24')
	assert.equal(one.leader, 'A Leader')
	assert.deepEqual([one.start, one.end], [new Date(2026, 0, 4, 9), new Date(2026, 0, 4, 10, 15)])
	const many = calendarEvents(answer(`<items>${item('Late', '2026-01-04', '23:00:00', '01:00:00')}${item('Early', '2026-01-04', '08:00:00', '09:00:00')}</items>`))
	assert.deepEqual(many.map((event) => event.name), ['Early', 'Late'])
	assert.deepEqual(many[1].end, new Date(2026, 0, 5, 1))
})

test('filter', () => {
	assert.ok(nameFilter('')('anything'))
	assert.ok(nameFilter('worship, SERVICE')('Sunday Service'))
	assert.ok(!nameFilter('worship, service,')('Potluck'))
})

test('variables: every one has a value, with or without information', () => {
	const ids = variableDefinitions.map((variable) => variable.variableId).sort()
	assert.deepEqual(Object.keys(variableValues({})).sort(), ids)
	const events = calendarEvents(answer(`<items>${item('First', '2026-01-04', '09:00:00', '10:15:00')}${item('Second', '2026-01-04', '11:00:00', '12:15:00')}${item('Potluck', '2026-01-05', '18:00:00', '20:00:00')}</items>`))
	const values = variableValues({ events, updated: new Date(2026, 0, 4, 9, 30) }, new Date(2026, 0, 4, 10))
	assert.deepEqual(Object.keys(values).sort(), ids)
	assert.equal(values.now_name, 'First')
	assert.equal(values.now_remaining, '15:00')
	assert.equal(values.next_name, 'Second')
	assert.equal(values.next_time, '11:00 AM')
	assert.equal(values.next_date, 'Sun, Jan 4')
	assert.equal(values.next_countdown, '1:00:00')
	assert.equal(values.event_2_name, 'Potluck')
	assert.equal(values.event_3_name, '')
	assert.equal(values.today_count, 2)
	assert.equal(variableValues({ events }, new Date(2026, 0, 4), true).next_time, '09:00')
	// At the moment one ends and between events
	assert.equal(variableValues({ events }, new Date(2026, 0, 4, 10, 15)).now_name, '')
	assert.equal(variableValues({ events }, new Date(2026, 0, 4, 11)).now_name, 'Second')
})

test('countdown and days', () => {
	assert.equal(countdown(-5), '0:00')
	assert.equal(countdown(65000), '1:05')
	assert.equal(countdown(90000000), '1d 1h')
	assert.equal(dayString(new Date(2026, 0, 1), -1), '2025-12-31')
})

const attendance = (occurrence, topic, more = '') => `<event id="756"><name>Sunday Morning Service</name><occurrence>${occurrence}</occurrence><did_not_meet>false</did_not_meet><topic>${topic}</topic>${more}</event>`

test('attendance keeps the newest past event, and no names', () => {
	const people = '<attendees><attendee id="10"><first_name>Ben</first_name></attendee><attendee id="25"><first_name>Sarah</first_name></attendee></attendees><head_count>120</head_count>'
	const latest = latestAttendance(answer(`<events count="3">${attendance('2026-01-04 09:00:00', 'Old')}${attendance('2026-01-11 09:00:00', 'Grace', people)}${attendance('2026-01-18 09:00:00', 'Future')}</events>`), undefined, new Date(2026, 0, 12))
	assert.deepEqual(latest, { name: 'Sunday Morning Service', start: new Date(2026, 0, 11, 9), topic: 'Grace', headCount: '120', attendees: 2 })
	assert.equal(latestAttendance(answer('<events count="0"/>')), null)
})

test('usage is found wherever it is in the answer', () => {
	assert.deepEqual(apiUsage(answer('<items><item><daily_limit>10000</daily_limit><counter>12</counter></item></items>')), { counter: '12', limit: '10000' })
	assert.deepEqual(apiUsage(answer('')), { counter: '', limit: '' })
})

test('lookups', () => {
	const response = answer(`<events count="2"><event id="1"><name>One</name><group id="9">Everyone</group></event><event id="2"><name>Two</name></event></events>
		<answers><title>Title</title><answer_value>Grace</answer_value><title>Speaker</title><answer_value>Someone</answer_value></answers>`)
	assert.equal(findValue(response, 'events.event.name'), 'One')
	assert.equal(findValue(response, 'events.event.2.name'), 'Two')
	assert.equal(findValue(response, 'events.event.last.name'), 'Two')
	assert.equal(findValue(response, 'events.event.1.group'), 'Everyone')
	assert.equal(findValue(response, 'events.event.1.group.@id'), '9')
	assert.equal(findValue(response, 'answers.answer_value.2'), 'Someone')
	assert.throws(() => findValue(response, 'events.event.3.name'), /Nothing found at "3"/)
	assert.throws(() => findValue(response, 'events.event'), /Add one of: name, group/)
	assert.throws(() => findValue(response, ''), /more than one value/)
	assert.deepEqual(lookupParameters('?id=7&srv=create_event&last_name=O%27Neil'), { id: '7', last_name: "O'Neil" })
	assert.equal(lookupVariable(' Sermon Title! '), 'lookup_sermon_title_')
})

test('plain text', () => {
	assert.equal(plainText('<p>Join  us</p><p>at <a href="x">church</a></p>'), 'Join us at church')
	assert.equal(plainText('5 < 6 > 4'), '5 < 6 > 4')
	assert.equal(plainText(undefined), '')
})

// Stands in for Church Community Builder. Preloaded into the module's process by module.test.js, which can change MODE.
let mode = 'ok'
process.on('message', (message) => { if (message.mode) mode = message.mode })
const pad = (n) => String(n).padStart(2, '0')
globalThis.fetch = async (url, options) => {
	const service = url.searchParams.get('srv')
	process.send({ fetched: { service, host: url.host, query: Object.fromEntries(url.searchParams), auth: options.headers.Authorization, redirect: options.redirect } })
	const answer = (content, status = 200) => new Response(`<?xml version="1.0"?><ccb_api><response>${content}</response></ccb_api>`, { status })
	if (mode === 'login') return answer('<error number="002" type="Service Permission">Invalid Username or Password.</error>', 401)
	if (mode === 'busy') return new Response('', { status: 429, headers: { 'Retry-After': '1' } })
	if (service === 'public_calendar_listing') {
		const start = new Date(Date.now() + 5 * 60000)
		return answer(`<items count="1"><item><date>${start.getFullYear()}-${pad(start.getMonth() + 1)}-${pad(start.getDate())}</date><event_name ccb_id="1">Sunday Service</event_name><start_time>${pad(start.getHours())}:${pad(start.getMinutes())}:${pad(start.getSeconds())}</start_time><end_time>23:59:59</end_time></item></items>`)
	}
	if (service === 'attendance_profiles') return answer('<error number="110" type="Service Permission">You do not have permission to use this service.</error>')
	if (service === 'api_status') return answer('<daily_limit>10000</daily_limit><counter>3</counter>')
	if (service === 'form_responses') return answer('<form_responses count="1"><form_response id="1"><answers><title>Sermon</title><answer_value>Grace</answer_value></answers></form_response></form_responses>')
	return answer('<error number="100" type="x">Unknown service</error>')
}

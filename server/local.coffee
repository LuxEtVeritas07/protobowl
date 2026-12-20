store = require './question_store'
fs = require 'fs'
path = require 'path'
crypto = require 'crypto'

cleanText = (value) -> String(value or '').replace(/\s+/g, ' ').trim()

room_dir = path.join process.cwd(), 'data', 'rooms'

ensure_room_dir = ->
	try
		fs.mkdirSync room_dir, { recursive: true }
	catch err
		throw err unless err?.code is 'EEXIST'

safe_room_filename = (name) ->
	encodeURIComponent(String(name).slice(0, 180)) + '.json'

room_path = (name) -> path.join room_dir, safe_room_filename(name)

initialize_remote = (cb) ->
	ensure_room_dir()
	store.initialize_remote cb

archiveRoom = (room, cb) ->
	return cb?(room?.name) unless room?.serialize
	try
		ensure_room_dir()
		room.archived = Date.now()
		data = room.serialize()
		file = room_path room.name
		tmp = file + '.tmp-' + process.pid + '-' + Date.now() + '-' + crypto.randomBytes(4).toString('hex')
		fs.writeFile tmp, JSON.stringify(data), 'utf8', (err) ->
			if err
				console.error 'failed writing room archive', room.name, err
				return cb?(room.name)
			fs.rename tmp, file, (rename_err) ->
				console.error 'failed committing room archive', room.name, rename_err if rename_err
				cb?(room.name)
	catch err
		console.error 'failed archiving room', room?.name, err
		cb?(room?.name)

loadRoom = (name, cb) ->
	file = room_path name
	fs.readFile file, 'utf8', (err, text) ->
		return cb(null) if err
		try
			cb JSON.parse(text)
		catch parse_err
			console.error 'corrupt room archive', name, parse_err
			cb null

removeRoom = (name) ->
	fs.unlink room_path(name), -> null

listArchived = (cb) ->
	ensure_room_dir()
	fs.readdir room_dir, (err, files) ->
		return cb([]) if err
		cb((decodeURIComponent(file.replace(/\.json$/, '')) for file in files when /\.json$/.test(file)).sort())

account_file = path.join process.cwd(), 'data', 'accounts.json'
account_cache = null

load_accounts = ->
	return account_cache if account_cache
	try
		account_cache = JSON.parse(fs.readFileSync(account_file, 'utf8'))
	catch err
		account_cache = {}
	account_cache

save_accounts = ->
	ensure_room_dir()
	tmp = account_file + '.tmp-' + process.pid
	fs.writeFileSync tmp, JSON.stringify(account_cache or {})
	fs.renameSync tmp, account_file

login_attempts = {}

verify_account = (email, password, cb) ->
	email = String(email or '').trim().toLowerCase()
	password = String(password or '')
	now = Date.now()
	attempts = (login_attempts[email] or []).filter (time) -> now - time < 60000
	login_attempts[email] = attempts
	if attempts.length >= 8
		return cb(false, 'too many login attempts; wait a minute and try again')
	attempts.push now
	return cb(false, 'invalid email address') unless /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) and email.length < 160
	return cb(false, 'password must be at least 8 characters') unless password.length >= 8 and password.length <= 200
	accounts = load_accounts()
	if accounts[email]
		try
			[salt, expected] = accounts[email].split('$')
		catch err
			return cb(false, 'account record is corrupt')
		return crypto.scrypt password, salt, 32, (err, actual_key) ->
			return cb(false, 'account record is corrupt') if err
			actual = actual_key.toString('hex')
			ok = crypto.timingSafeEqual(Buffer.from(actual, 'hex'), Buffer.from(expected, 'hex'))
			delete login_attempts[email] if ok
			cb(ok, 'incorrect password')
	else
		salt = crypto.randomBytes(16).toString('hex')
		crypto.scrypt password, salt, 32, (err, key) ->
			return cb(false, 'could not save account') if err
			accounts[email] = salt + '$' + key.toString('hex')
			try
				save_accounts()
			catch err
				delete accounts[email]
				return cb(false, 'could not save account')
			delete login_attempts[email]
			cb(true)


check_moderator_pw = (player, password, cb) ->
	key = process.env.PROTOBOWL_MODERATOR_KEY or process.env.PROTOBOWL_ADMIN_KEY or ''
	if key and String(password or '') is key
		cb { name: 'Moderator', jurisdiction: [String(player?.room?.name or '').toLowerCase(), '*'] }
	else
		cb null


handle_report = (data) ->
	ensure_room_dir()
	line = JSON.stringify({ date: new Date().toISOString(), report: data }) + '\n'
	fs.appendFile path.join(process.cwd(), 'data', 'reports.jsonl'), line, -> null

count_unfixed = (cb) -> cb 0

cookie_secret = ->
	return process.env.PROTOBOWL_COOKIE_SECRET if process.env.PROTOBOWL_COOKIE_SECRET
	secret_file = path.join process.cwd(), 'data', 'cookie-secret'
	try
		return fs.readFileSync(secret_file, 'utf8').trim()
	catch err
		ensure_room_dir()
		secret = crypto.randomBytes(32).toString('hex')
		fs.writeFileSync secret_file, secret, { mode: 384 }
		secret

generate_hmac = (cookie_base) ->
	crypto.createHmac('sha256', cookie_secret()).update(cookie_base).digest('hex')

secure_cookie = (data) ->
	cookie_base = encodeURIComponent(JSON.stringify(data))
	return generate_hmac(cookie_base) + '&' + cookie_base

parse_cookie = (string) ->
	try
		[pseudo_hmac, cookie_base] = String(string or '').split('&')
		expected = generate_hmac(cookie_base or '')
		valid = pseudo_hmac and cookie_base and pseudo_hmac.length is expected.length and crypto.timingSafeEqual(Buffer.from(pseudo_hmac), Buffer.from(expected))
		if valid
			data = JSON.parse(decodeURIComponent(cookie_base))
			# Authenticated cookies expire after thirty days. Rooms and scores are
			# still keyed to the stable email hash, so signing in again restores them.
			if data?.time and Date.now() - data.time < 30 * 24 * 60 * 60 * 1000
				return data
	return null


leaderboard_file = path.join process.cwd(), 'data', 'leaderboard.json'

read_leaderboard = ->
	try
		JSON.parse(fs.readFileSync(leaderboard_file, 'utf8'))
	catch err
		{}

write_leaderboard = (data) ->
	try
		fs.mkdirSync path.join(process.cwd(), 'data'), { recursive: true }
		tmp = leaderboard_file + '.tmp-' + process.pid + '-' + Date.now()
		fs.writeFileSync tmp, JSON.stringify(data)
		fs.renameSync tmp, leaderboard_file
	catch err
		console.error 'failed writing leaderboard', err

record_score = (entry) ->
	return unless entry?.key and typeof entry.correct is 'boolean'
	board = read_leaderboard()
	row = board[entry.key] or { name: '', correct: 0, wrong: 0, points: 0, interrupts: 0, early: 0, rooms: {} }
	row.name = cleanText(entry.name or row.name or 'Anonymous').slice(0, 80)
	if entry.correct
		row.correct++
		row.points += 10
		row.early++ if entry.early
	else
		row.wrong++
		row.points -= 5 if entry.interrupt
	row.interrupts++ if entry.interrupt and !entry.correct
	row.rooms[cleanText(entry.room or '').slice(0, 80)] = true if entry.room
	row.last_active = new Date().toISOString()
	board[entry.key] = row
	write_leaderboard board

leaderboard = (cb) ->
	rows = []
	for key, row of read_leaderboard()
		rows.push {
			name: row.name or 'Anonymous',
			correct: row.correct or 0,
			wrong: row.wrong or 0,
			points: row.points or 0,
			interrupts: row.interrupts or 0,
			early: row.early or 0,
			rooms: Object.keys(row.rooms or {}).length,
			last_active: row.last_active
		}
	rows.sort (a, b) -> (b.points - a.points) or (b.correct - a.correct) or (a.wrong - b.wrong)
	cb rows.slice(0, 100)

exports.get_by_id = store.get_by_id
exports.get_question = store.get_question
exports.count_questions = store.count_questions
exports.get_categories = store.get_categories
exports.get_difficulties = store.get_difficulties
exports.get_parameters = store.get_parameters
exports.get_types = store.get_types
exports.initialize_remote = initialize_remote
exports.ready = store.ready
exports.handle_report = handle_report
exports.count_unfixed = count_unfixed
exports.archiveRoom = archiveRoom
exports.loadRoom = loadRoom
exports.removeRoom = removeRoom
exports.listArchived = listArchived
exports.secure_cookie = secure_cookie
exports.parse_cookie = parse_cookie
exports.verify_account = verify_account
exports.check_moderator_pw = check_moderator_pw
exports.metadata = store.metadata
exports.update_question = store.update_question
exports.record_score = record_score
exports.leaderboard = leaderboard

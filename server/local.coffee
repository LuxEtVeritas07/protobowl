fs = require 'fs'
path = require 'path'
zlib = require 'zlib'
crypto = require 'crypto'

taxonomy = require '../shared/taxonomy'

questions = []
year_bounds = { min: null, max: null }
load_error = null

sha1 = (text) ->
	hash = crypto.createHash('sha1')
	hash.update(text + '')
	hash.digest('hex')

inflate_question = (entry) ->
	return null unless entry?.source?.buffer?
	try
		JSON.parse entry.source.buffer.toString('utf8', entry.start, entry.end)
	catch err
		null

string_field_patterns = {}
number_field_patterns = {}

json_string_field = (line, key) ->
	pattern = string_field_patterns[key]
	unless pattern
		pattern = string_field_patterns[key] = new RegExp('(?:^|[{,])\\s*"' + key + '"\\s*:\\s*"((?:\\\\.|[^"\\\\])*)"')
	match = line.match(pattern)
	return null unless match
	try
		JSON.parse('"' + match[1] + '"')
	catch err
		match[1]

json_number_field = (line, key) ->
	pattern = number_field_patterns[key]
	unless pattern
		pattern = number_field_patterns[key] = new RegExp('(?:^|[{,])\\s*"' + key + '"\\s*:\\s*(-?\\d+)')
	match = line.match(pattern)
	if match then parseInt(match[1], 10) else null

extract_line_metadata = (line) ->
	metadata = {
		qid: json_string_field(line, 'qid'),
		_id: json_string_field(line, '_id'),
		id: json_string_field(line, 'id'),
		type: json_string_field(line, 'type'),
		category: json_string_field(line, 'category'),
		difficulty: json_string_field(line, 'difficulty'),
		packet_difficulty: json_string_field(line, 'packet_difficulty'),
		tournament: json_string_field(line, 'tournament'),
		round: json_string_field(line, 'round'),
		year: json_number_field(line, 'year') or json_string_field(line, 'year')
	}
	metadata.type = 'qb' unless metadata.type
	metadata

pack_question = (q) ->
	entry = {
		qid: q.qid,
		_id: q._id,
		id: q.id,
		type: q.type,
		category: q.category,
		difficulty: q.difficulty,
		packet_difficulty: q.packet_difficulty,
		year: q.year,
		source: null,
		start: 0,
		end: 0
	}
	entry

ensure_dir = (dir) ->
	parts = path.resolve(dir).split(path.sep)
	current = if parts[0] is '' then path.sep else parts.shift()
	for part in parts when part
		current = path.join(current, part)
		unless fs.existsSync(current)
			fs.mkdirSync(current)

candidate_question_paths = ->
	if process.env.PROTOBOWL_QUESTIONS
		return [process.env.PROTOBOWL_QUESTIONS]
	paths = []
	data_dirs = [
		path.resolve(__dirname, '../../data'),
		path.resolve(__dirname, '../data'),
		path.resolve(process.cwd(), 'data')
	]
	seen_dirs = {}
	for data_dir in data_dirs
		continue if seen_dirs[data_dir] or !fs.existsSync(data_dir)
		seen_dirs[data_dir] = true
		try
			files = fs.readdirSync(data_dir).sort()
			for file in files when /\.jsonl(\.gz)?$/.test(file)
				paths.push path.join(data_dir, file)
		catch err
			console.warn 'could not list question data directory', data_dir, err.message
	paths

refresh_year_bounds = ->
	min = null
	max = null
	for q in questions
		year = parseInt(q.year, 10) || 0
		continue unless year
		min = year if min is null or year < min
		max = year if max is null or year > max
	year_bounds = { min, max }

load_questions = ->
	loaded_any = false
	loaded_questions = []
	seen_qids = {}
	for filename in candidate_question_paths()
		continue unless filename and fs.existsSync(filename)
		try
			data = fs.readFileSync(filename)
			if /\.gz$/.test(filename)
				data = zlib.gunzipSync(data)
			added = 0
			source = { buffer: Buffer.allocUnsafe(Math.max(1024, data.length)) }
			offset = 0
			line_start = 0
			while line_start < data.length
				line_end = data.indexOf(10, line_start)
				line_end = data.length if line_end is -1
				if line_end > line_start
					original_line = data.toString('utf8', line_start, line_end)
					if original_line.trim()
						try
							metadata = extract_line_metadata(original_line)
							if metadata.qid or metadata.category or metadata.difficulty
								item = null
							else
								item = JSON.parse(original_line)
							if item
								q = taxonomy.canonicalize_question(item)
								line = JSON.stringify(q)
								use_original = false
							else
								raw_metadata = {}
								for key, value of metadata
									raw_metadata[key] = value
								q = taxonomy.canonicalize_question(metadata)
								unchanged = true
								for key, value of q
									unchanged = false if raw_metadata[key] isnt value
								if unchanged
									line = null
									use_original = true
								else
									q = taxonomy.canonicalize_question(JSON.parse(original_line))
									line = JSON.stringify(q)
									use_original = false
							key = q.qid or q._id or q.id or sha1(original_line)
							unless seen_qids[key]
								seen_qids[key] = true
								size = if use_original then line_end - line_start else Buffer.byteLength(line, 'utf8')
								if offset + size > source.buffer.length
									expanded = Buffer.allocUnsafe(Math.max(offset + size, source.buffer.length * 2))
									source.buffer.copy expanded, 0, 0, offset
									source.buffer = expanded
								entry = pack_question(q)
								entry.source = source
								entry.start = offset
								entry.end = entry.start + size
								if use_original
									data.copy source.buffer, offset, line_start, line_end
								else
									source.buffer.write(line, offset, 'utf8')
								offset = entry.end
								loaded_questions.push entry
								added++
						catch err
							console.warn 'skipping malformed question line in', filename, err.message
				line_start = line_end + 1
			console.log "loaded #{added} local questions from #{filename}"
			loaded_any = true
		catch err
			load_error = err
			console.error 'failed loading question corpus', filename, err.stack
	questions = loaded_questions
	refresh_year_bounds()
	unless loaded_any
		console.warn 'no local question corpus found; set PROTOBOWL_QUESTIONS or run tools/build_question_corpus.py'
	loaded_any

initialize_remote = (cb) ->
	load_questions()
	cb() if cb

normalize_year = (value) ->
	year = parseInt(value, 10)
	if isNaN(year) then null else year

packet_difficulty_matches = (actual, requested) ->
	return true unless requested
	normalize = (value) -> taxonomy.canonical_packet_difficulty(value) or (value + '')
	normalize(actual) is normalize(requested)

category_filter_matches = (question_category, filter_category) ->
	return true unless filter_category
	if typeof filter_category is 'object'
		for cat, count of filter_category when count > 0
			return true if taxonomy.category_matches(question_category, cat)
		return false
	taxonomy.category_matches(question_category, filter_category)

question_matches = (q, type, diff, cat, options = {}) ->
	return false if type and q.type isnt type
	return false if diff and taxonomy.canonical_difficulty(q.difficulty) isnt taxonomy.canonical_difficulty(diff)
	return false unless category_filter_matches(q.category, cat)
	return false unless packet_difficulty_matches(q.packet_difficulty, options.packet_difficulty)
	min_year = normalize_year(options.min_year)
	max_year = normalize_year(options.max_year)
	if min_year or max_year
		year = normalize_year(q.year)
		return false unless year
		return false if min_year and year < min_year
		return false if max_year and year > max_year
	true

filterQuestions = (diff, cat, options = {}, type = 'qb') ->
	questions.filter (q) -> question_matches q, type, diff, cat, options

listProps = (prop) ->
	propmap = {}
	for q in questions
		propmap[q[prop]] = 1 if q[prop]
	return (p for p of propmap).sort()

sorted_categories = (values) ->
	remaining = {}
	remaining[value] = 1 for value in values
	ordered = []
	for cat in taxonomy.canonical_categories
		if remaining[cat]
			ordered.push cat
			delete remaining[cat]
	ordered.concat((cat for cat of remaining).sort())

fisher_yates = (i) ->
	return [] if i is 0
	arr = [0...i]
	while --i
		j = Math.floor(Math.random() * (i+1))
		[arr[i], arr[j]] = [arr[j], arr[i]]
	arr

handle_report = (data) ->
	try
		report_dir = process.env.PROTOBOWL_REPORT_DIR || path.resolve(process.cwd(), 'data')
		ensure_dir(report_dir)
		data.reported_at = new Date().toISOString()
		fs.appendFileSync path.join(report_dir, 'reports.jsonl'), JSON.stringify(data) + '\n'
	catch err
		console.error 'could not persist question report', err

get_types = -> ['qb']

count_questions = (type, diff, cat, cb, options = {}) ->
	cb filterQuestions(diff, cat, options, type).length

get_categories = (type) -> sorted_categories(listProps('category'))

get_difficulties = (type) ->
	order = ['MS', 'HS', 'College', 'Open']
	existing = listProps('difficulty')
	ordered = []
	for diff in order
		if diff in existing
			ordered.push diff
	ordered.concat((diff for diff in existing when diff not in ordered).sort())

get_packet_difficulties = (type) ->
	order = ['Novice', 'Regular', 'Hard', 'Expert']
	existing = listProps('packet_difficulty')
	(diff for diff in order when diff in existing)

get_parameters = (type, difficulty, cb, options = {}) ->
	# Parameter lists are intentionally global rather than dependent on the
	# active year range; this keeps every selector stable while the range moves.
	cb get_difficulties(type), get_categories(type)

get_year_bounds = (type, cb) ->
	cb year_bounds.min, year_bounds.max

get_offline_chunk = (index, cb) ->
	chunk_size = 1000
	start = Math.max(0, parseInt(index, 10) || 0) * chunk_size
	chunk = []
	for entry in questions[start...(start + chunk_size)]
		q = inflate_question(entry)
		continue unless q
		copy = {}
		for key, value of q
			copy[key] = value
		copy._id = { $oid: q.qid || q._id || q.id }
		chunk.push copy
	cb chunk

get_by_id = (id, cb) ->
	for q in questions
		if q.qid is id or q._id is id or q.id is id
			return cb inflate_question(q)
	cb null

get_question = (type, diff, cat, cb, options = {}) ->
	matches = filterQuestions(diff, cat, options, type)
	if matches.length is 0
		return cb null
	# Random selection is O(n) for filtering and O(1) for selection. The old
	# implementation retained a complete shuffled queue for every parameter
	# combination, which multiplied memory usage on small hosted instances.
	cb inflate_question(matches[Math.floor(Math.random() * matches.length)])

room_state_dir = ->
	process.env.PROTOBOWL_ROOM_DIR || path.resolve(process.cwd(), 'data/rooms')

room_filename = (name) ->
	path.join room_state_dir(), sha1('room:' + name) + '.json'

archiveRoom = (room, cb) ->
	return cb?(room?.name) unless room?.serialize
	try
		ensure_dir(room_state_dir())
		data = room.serialize()
		data.archived = Date.now()
		room.archived = data.archived
		filename = room_filename(room.name)
		tmpfile = filename + '.tmp-' + process.pid
		fs.writeFileSync tmpfile, JSON.stringify(data)
		fs.renameSync tmpfile, filename
		cb?(room.name)
	catch err
		console.error 'could not archive room', room?.name, err
		cb?(room?.name)

loadRoom = (name, cb) ->
	filename = room_filename(name)
	fs.readFile filename, 'utf8', (err, data) ->
		if err or !data
			return cb null
		try
			cb JSON.parse(data)
		catch parse_err
			console.error 'ignoring corrupt room archive', filename, parse_err
			cb null

listArchived = (cb) ->
	dir = room_state_dir()
	fs.readdir dir, (err, files) ->
		return cb [] if err
		list = []
		for file in files when /\.json$/.test(file)
			try
				stat = fs.statSync(path.join(dir, file))
				list.push { file, modified: stat.mtime }
		list.sort (a, b) -> b.modified - a.modified
		cb list

generate_hmac = (cookie_base) ->
	cookie_secret = process.env.PROTOBOWL_COOKIE_SECRET || 'change me'
	if cookie_secret is 'change me' and process.env.NODE_ENV is 'production'
		console.warn 'PROTOBOWL_COOKIE_SECRET is not set; using an insecure development cookie secret'
	crypto.createHmac('sha256', cookie_secret).update(cookie_base).digest('hex')

secure_compare = (left, right) ->
	left = Buffer.from(left + '', 'utf8')
	right = Buffer.from(right + '', 'utf8')
	return false unless left.length is right.length
	crypto.timingSafeEqual(left, right)

secure_cookie = (data) ->
	cookie_base = encodeURIComponent(JSON.stringify(data))
	return generate_hmac(cookie_base) + '&' + cookie_base

parse_cookie = (string) ->
	try
		[pseudo_hmac, cookie_base] = (string + '').split('&')
		if secure_compare(generate_hmac(cookie_base), pseudo_hmac)
			return JSON.parse(decodeURIComponent(cookie_base))
	return null

admin_key = -> process.env.PROTOBOWL_ADMIN_KEY || ''

authorized = (req, cb) ->
	unless admin_key()
		# Without an explicit key, the administrative console is a local
		# operator tool rather than a public unauthenticated control panel.
		address = req.ip || req.connection?.remoteAddress || ''
		return cb(address in ['127.0.0.1', '::1', '::ffff:127.0.0.1'])
	cookie = parse_cookie(req.cookies?.protoadmin || '')
	cb !!(cookie and cookie.admin is true and cookie.time > Date.now() - 1000 * 60 * 60 * 12)

authenticate = (req, res) ->
	if admin_key() and secure_compare(req.body?.chell || '', admin_key())
		res.cookie 'protoadmin', secure_cookie({admin: true, time: Date.now()}), { httpOnly: true, sameSite: 'lax' }
		res.redirect '/stalkermode'
	else
		res.redirect '/401'

check_moderator_pw = (user, pw, cb) ->
	password = process.env.PROTOBOWL_MODERATOR_PASSWORD || ''
	if password and secure_compare(pw || '', password)
		cb { name: user.name || 'moderator', jurisdiction: ['*'] }
	else
		cb null

exports.get_offline_chunk = get_offline_chunk
exports.get_by_id = get_by_id
exports.get_question = get_question
exports.count_questions = count_questions
exports.get_categories = get_categories
exports.get_difficulties = get_difficulties
exports.get_packet_difficulties = get_packet_difficulties
exports.get_parameters = get_parameters
exports.get_year_bounds = get_year_bounds
exports.get_types = get_types
exports.initialize_remote = initialize_remote
exports.handle_report = handle_report
exports.archiveRoom = archiveRoom
exports.loadRoom = loadRoom
exports.listArchived = listArchived
exports.secure_cookie = secure_cookie
exports.parse_cookie = parse_cookie
exports.authorized = authorized
exports.authenticate = authenticate
exports.check_moderator_pw = check_moderator_pw
exports.ready = (fn) -> fn()

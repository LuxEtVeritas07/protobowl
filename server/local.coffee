fs = require 'fs'
path = require 'path'
zlib = require 'zlib'
https = require 'https'
os = require 'os'
crypto = require 'crypto'
QuestionUtils = require '../shared/question-utils'

row_fd = null
row_offsets = []
question_meta = []
question_ids = {}
question_cache = {}
question_cache_order = []
queues = {}
initialized = false
loading_remote = false
ready_callbacks = []
room_store = {}
room_store_loaded = false
fallback_cookie_secret = require('crypto').randomBytes(32).toString('hex')

default_database = ->
	return process.env.PROTOBOWL_QUESTIONS if process.env.PROTOBOWL_QUESTIONS
	candidates = [
		path.join(__dirname, '..', 'data', 'questions.jsonl.gz'),
		path.join(__dirname, '..', '..', 'data', 'questions.jsonl.gz'),
		path.join(process.cwd(), 'data', 'questions.jsonl.gz')
	]
	for candidate in candidates
		return candidate if fs.existsSync(candidate)
	candidates[0]

interned_strings = {}
intern_string = (value) ->
	return value unless value
	key = value + ''
	interned_strings[key] = key unless interned_strings[key]
	interned_strings[key]

cache_question = (index, question) ->
	unless question_cache[index]
		question_cache_order.push index
	question_cache[index] = question
	while question_cache_order.length > 500
		old_index = question_cache_order.shift()
		delete question_cache[old_index] unless old_index is index
	question

parse_row = (index) ->
	return question_cache[index] if question_cache[index]
	start = row_offsets[index]
	end = row_offsets[index + 1]
	return null unless row_fd? and start? and end? and end > start
	length = end - start
	buffer = Buffer.allocUnsafe(length)
	fs.readSync(row_fd, buffer, 0, length, start)
	line = buffer.toString('utf8').trim()
	return null unless line
	question = QuestionUtils.normalizeQuestion(JSON.parse(line))
	question.qid = "local-#{index + 1}" unless question.qid
	cache_question(index, question)

question_cache_file = (file, data) ->
	return file unless /\.gz$/.test(file)
	stat = fs.statSync(file)
	key = crypto.createHash('sha1').update("#{file}:#{stat.size}:#{stat.mtimeMs}").digest('hex')
	cache_file = path.join(os.tmpdir(), "protobowl-questions-#{key}.jsonl")
	unless fs.existsSync(cache_file) and fs.statSync(cache_file).size is data.length
		temporary = cache_file + '.tmp'
		fs.writeFileSync temporary, data
		fs.renameSync temporary, cache_file
	cache_file

add_question_meta = (raw, index) ->
	question = QuestionUtils.normalizeQuestion(raw)
	return false unless question.question and question.answer
	question.qid = "local-#{index + 1}" unless question.qid
	question_ids[question.qid] = index
	question_meta.push {
		category: intern_string(question.category),
		difficulty: intern_string(question.difficulty),
		round: intern_string(question.round),
		tournament: intern_string(question.tournament),
		type: intern_string(question.type),
		year: question.year
	}
	true

load_database_file = (file) ->
	data = fs.readFileSync file
	data = zlib.gunzipSync(data) if /\.gz$/.test(file)
	row_offsets = []
	question_meta = []
	question_ids = {}
	question_cache = {}
	question_cache_order = []
	queues = {}
	position = 0
	count = 0
	while position < data.length
		newline = data.indexOf(10, position)
		newline = data.length if newline is -1
		row_offsets.push position
		position = newline + 1
	row_offsets.push data.length
	for row_index in [0...row_offsets.length - 1]
		start = row_offsets[row_index]
		end = row_offsets[row_index + 1]
		line = data.toString('utf8', start, end).trim()
		if line and add_question_meta(JSON.parse(line), row_index)
			count++
		else
			question_meta.push null
	row_file = question_cache_file(file, data)
	row_fd = fs.openSync(row_file, 'r')
	console.log "loaded #{count} local questions from #{file}"

finish_loading = ->
	return if initialized
	initialized = true
	callbacks = ready_callbacks.slice(0)
	ready_callbacks = []
	callback() for callback in callbacks

download_database = (url, destination) ->
	return if loading_remote
	loading_remote = true
	file = fs.createWriteStream(destination)
	https.get url, (res) ->
		if res.statusCode isnt 200
			res.resume()
			console.error "question download failed with HTTP #{res.statusCode}"
			finish_loading()
			return
		res.pipe(file)
		file.on 'finish', ->
			file.close ->
				try
					load_database_file destination
				catch err
					console.error 'could not parse downloaded question database', err
				finish_loading()
	.on 'error', (err) ->
		console.error 'question download failed', err
		finish_loading()

initialize_remote = (cb) ->
	ready_callbacks.push cb if cb
	return if initialized
	try
		load_database_file default_database() if question_meta.length is 0 and fs.existsSync(default_database())
	catch err
		console.error 'could not load bundled question database', err

	if question_meta.length is 0 and process.env.PROTOBOWL_QUESTIONS_URL
		destination = path.join(__dirname, '..', 'data', 'downloaded-questions.jsonl.gz')
		download_database process.env.PROTOBOWL_QUESTIONS_URL, destination
	else
		finish_loading()

listProps = (prop) ->
	propmap = {}
	for q in question_meta when q
		propmap[q[prop]] = 1 if q[prop]
	return (p for p of propmap).sort()

listYears = ->
	years = {}
	years[q.year] = 1 for q in question_meta when q and q.year
	return (parseInt(year, 10) for year of years).sort (a, b) -> a - b

category_for_distribution = (cat) ->
	return cat unless cat and typeof cat is 'object'
	total = 0
	total += weight for name, weight of cat when weight > 0
	return null unless total > 0
	pick = Math.random() * total
	for name, weight of cat when weight > 0
		pick -= weight
		return name if pick <= 0
	null

build_filters = (type, diff, cat, extra = {}) ->
	filters = {}
	for key, value of extra
		filters[key] = value
	if type is 'scibowl'
		filters.type = 'qb'
		filters.category = 'Science'
	else
		filters.type = type if type
		filters.category = cat if typeof cat is 'string' and cat.length > 0
	filters.difficulty = diff if diff
	filters

filterIndexes = (type, diff, cat, extra) ->
	filters = build_filters(type, diff, cat, extra)
	matches = []
	for q, index in question_meta
		continue unless q and QuestionUtils.questionMatchesFilters(q, filters)
		if cat and typeof cat is 'object'
			matches.push index if (cat[q.category] || 0) > 0
		else
			matches.push index
	matches

filterQuestions = (type, diff, cat, extra) ->
	(parse_row(index) for index in filterIndexes(type, diff, cat, extra))

fisher_yates = (i) ->
	return [] if i is 0
	arr = [0...i]
	while --i
		j = Math.floor(Math.random() * (i + 1))
		[arr[i], arr[j]] = [arr[j], arr[i]]
	arr

filter_key = (type, diff, cat, extra = {}) ->
	JSON.stringify({ filters: build_filters(type, diff, cat, extra), distribution: cat })

queue_for = (type, diff, cat, extra) ->
	key = filter_key(type, diff, cat, extra)
	if !queues[key] or queues[key].length is 0
		filtered = filterIndexes(type, diff, cat, extra)
		queues[key] = (filtered[index] for index in fisher_yates(filtered.length))
	queues[key]

room_store_file = ->
	process.env.PROTOBOWL_ROOMS || path.join(process.cwd(), 'data', 'rooms.json')

load_room_store = ->
	return if room_store_loaded
	room_store_loaded = true
	try
		if fs.existsSync(room_store_file())
			parsed = JSON.parse(fs.readFileSync(room_store_file(), 'utf8'))
			room_store = parsed || {}
			console.log "loaded #{Object.keys(room_store).length} archived rooms"
	catch err
		console.error 'could not load archived rooms', err
		room_store = {}

persist_room_store = ->
	try
		fs.mkdirSync(path.dirname(room_store_file()), { recursive: true })
		temporary = room_store_file() + '.tmp'
		fs.writeFileSync temporary, JSON.stringify(room_store), 'utf8'
		fs.renameSync temporary, room_store_file()
	catch err
		console.error 'could not save archived rooms', err

archiveRoom = (room, cb) ->
	return cb?(room?.name) unless room?.serialize
	load_room_store()
	data = room.serialize()
	data.archived = Date.now()
	room.archived = data.archived
	room_store[room.name] = data
	persist_room_store()
	cb?(room.name)

loadRoom = (name, cb) ->
	load_room_store()
	cb room_store[name] || null

removeRoom = (name) ->
	load_room_store()
	delete room_store[name]
	persist_room_store()

listArchived = (cb) ->
	load_room_store()
	cb Object.keys(room_store).sort()

handle_report = (data) -> console.log 'question report', data

get_types = -> ['qb', 'scibowl']

count_questions = (type, diff, cat, cb, extra) ->
	if typeof cb isnt 'function' and typeof extra is 'function'
		[cb, extra] = [extra, cb]
	cb filterIndexes(type, diff, cat, extra).length

get_categories = (type) -> listProps('category')

get_difficulties = (type) ->
	listProps('difficulty').sort (a, b) ->
		a_rank = QuestionUtils.difficultySpec(a)?.rank || 99
		b_rank = QuestionUtils.difficultySpec(b)?.rank || 99
		a_rank - b_rank

get_tournaments = (type) -> listProps('tournament')

get_parameters = (type, difficulty, cb) ->
	cb get_difficulties(type), get_categories(type), get_tournaments(type), listYears()

get_by_id = (id, cb) -> cb parse_row(question_ids[id]) || null

get_question = (type, diff, cat, cb, extra) ->
	if typeof cb isnt 'function' and typeof extra is 'function'
		[cb, extra] = [extra, cb]
	cat = category_for_distribution(cat) if cat and typeof cat is 'object'
	queue = queue_for(type, diff, cat, extra)
	cb parse_row(queue.shift()) || null

exports.get_by_id = get_by_id
exports.get_question = get_question
exports.count_questions = count_questions
exports.get_categories = get_categories
exports.get_difficulties = get_difficulties
exports.get_tournaments = get_tournaments
exports.get_parameters = get_parameters
exports.get_types = get_types
exports.initialize_remote = initialize_remote
exports.handle_report = handle_report
exports.archiveRoom = archiveRoom
exports.loadRoom = loadRoom
exports.removeRoom = removeRoom
exports.listArchived = listArchived

exports.ready = (fn) ->
	if initialized
		fn()
	else
		ready_callbacks.push fn

generate_hmac = (cookie_base) ->
	cookie_secret = process.env.PROTOBOWL_COOKIE_SECRET || fallback_cookie_secret
	sha1(cookie_secret + sha1(sha1(cookie_base) + sha1(cookie_secret)))

sha1 = (text) ->
	hash = require('crypto').createHash('sha1')
	hash.update(text + '')
	hash.digest('hex')

exports.secure_cookie = (data) ->
	cookie_base = encodeURIComponent(JSON.stringify(data))
	return generate_hmac(cookie_base) + '&' + cookie_base

exports.parse_cookie = (string) ->
	try
		[pseudo_hmac, cookie_base] = string.split('&')
		if generate_hmac(cookie_base) is pseudo_hmac
			return JSON.parse(decodeURIComponent(cookie_base))
	return null

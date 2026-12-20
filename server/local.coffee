fs = require 'fs'
path = require 'path'
zlib = require 'zlib'
https = require 'https'
QuestionUtils = require '../shared/question-utils'

questions = []
question_ids = {}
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

add_question = (raw) ->
	question = QuestionUtils.normalizeQuestion(raw)
	return unless question.question and question.answer
	question.qid = "local-#{questions.length + 1}" unless question.qid
	questions.push question
	question_ids[question.qid] = question

load_database_file = (file) ->
	data = fs.readFileSync file
	data = zlib.gunzipSync(data) if /\.gz$/.test(file)
	count = 0
	for line in data.toString('utf8').split(/\r?\n/) when line.trim()
		add_question JSON.parse(line)
		count++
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
		load_database_file default_database() if questions.length is 0 and fs.existsSync(default_database())
	catch err
		console.error 'could not load bundled question database', err

	if questions.length is 0 and process.env.PROTOBOWL_QUESTIONS_URL
		destination = path.join(__dirname, '..', 'data', 'downloaded-questions.jsonl.gz')
		download_database process.env.PROTOBOWL_QUESTIONS_URL, destination
	else
		finish_loading()

listProps = (prop) ->
	propmap = {}
	for q in questions
		propmap[q[prop]] = 1 if q[prop]
	return (p for p of propmap).sort()

listYears = ->
	years = {}
	years[q.year] = 1 for q in questions when q.year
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

filterQuestions = (type, diff, cat, extra) ->
	filters = build_filters(type, diff, cat, extra)
	questions.filter (q) ->
		return false unless QuestionUtils.questionMatchesFilters(q, filters)
		if cat and typeof cat is 'object'
			(cat[q.category] || 0) > 0
		else
			true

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
		filtered = filterQuestions(type, diff, cat, extra)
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
	cb filterQuestions(type, diff, cat, extra).length

get_categories = (type) -> listProps('category')

get_difficulties = (type) ->
	listProps('difficulty').sort (a, b) ->
		a_rank = QuestionUtils.difficultySpec(a)?.rank || 99
		b_rank = QuestionUtils.difficultySpec(b)?.rank || 99
		a_rank - b_rank

get_tournaments = (type) -> listProps('tournament')

get_parameters = (type, difficulty, cb) ->
	cb get_difficulties(type), get_categories(type), get_tournaments(type), listYears()

get_by_id = (id, cb) -> cb question_ids[id] || null

get_question = (type, diff, cat, cb, extra) ->
	if typeof cb isnt 'function' and typeof extra is 'function'
		[cb, extra] = [extra, cb]
	cat = category_for_distribution(cat) if cat and typeof cat is 'object'
	queue = queue_for(type, diff, cat, extra)
	cb queue.shift() || null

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

# Basic static file server for the compiled client.

express = require 'express'
http = require 'http'
fs = require 'fs'
path = require 'path'

app = express()
server = http.Server(app)

target = process.env.PROTOBOWL_TARGET || 'debug'
compiled_root = path.resolve(__dirname, '..', target)
source_root = path.resolve(__dirname, '..', 'build', target)
static_root = if fs.existsSync(path.join(compiled_root, 'app.html')) then compiled_root else source_root
port = parseInt(process.env.STATIC_PORT || '5555', 10)

console.log "static server serving #{static_root}"

app.use express.logger()
app.use express.compress()
app.use (req, res, next) ->
	if /\.(?:js|css|png|jpg|jpeg|gif|ico|wav)(?:\?|$)/.test(req.url)
		res.header 'Cache-Control', 'public, max-age=86400'
	else
		res.header 'Cache-Control', 'no-cache'
	next()
app.use express.static(static_root)

send_app = (res) ->
	res.sendfile path.join(static_root, 'app.html')

app.get '/', (req, res) -> send_app(res)
app.get '/new', (req, res) -> send_app(res)
app.get '/offline.html', (req, res) -> res.sendfile path.join(static_root, 'offline.html')
app.get '/bookmarks', (req, res) -> send_app(res)
app.get '/:name', (req, res) -> send_app(res)
app.get '/:channel/:name', (req, res) -> send_app(res)

server.listen port, ->
	console.log "static client listening on port #{port}"

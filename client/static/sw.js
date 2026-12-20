'use strict';

var CACHE_NAME = 'protobowl-selfhosted-v1';
var CORE = [
	'/',
	'/app.js',
	'/protobowl.css',
	'/jquery.js',
	'/vendor/font-awesome/css/font-awesome.css',
	'/vendor/font-awesome/font/fontawesome-webfont.woff',
	'/offline/qb-0.js',
	'/offline/qb-1.js'
];

self.addEventListener('install', function(event) {
	event.waitUntil(caches.open(CACHE_NAME).then(function(cache) {
		return cache.addAll(CORE);
	}).then(function() { return self.skipWaiting(); }));
});

self.addEventListener('activate', function(event) {
	event.waitUntil(caches.keys().then(function(keys) {
		return Promise.all(keys.map(function(key) {
			if (key.indexOf('protobowl-selfhosted-') === 0 && key !== CACHE_NAME) return caches.delete(key);
		}));
	}).then(function() { return self.clients.claim(); }));
});

function cacheable(response) {
	return response && response.status === 200 && (response.type === 'basic' || response.type === 'default');
}

self.addEventListener('fetch', function(event) {
	var request = event.request;
	if (request.method !== 'GET') return;
	var url = new URL(request.url);
	if (url.origin !== location.origin || url.pathname.indexOf('/socket.io/') === 0) return;

	if (request.mode === 'navigate') {
		event.respondWith(fetch(request).then(function(response) {
			if (cacheable(response)) {
				var copy = response.clone();
				caches.open(CACHE_NAME).then(function(cache) { cache.put('/', copy); });
			}
			return response;
		}).catch(function() {
			return caches.match(request).then(function(found) {
				return found || caches.match('/');
			});
		}));
		return;
	}

	event.respondWith(fetch(request).then(function(response) {
		if (cacheable(response)) {
			var copy = response.clone();
			caches.open(CACHE_NAME).then(function(cache) { cache.put(request, copy); });
		}
		return response;
	}).catch(function() {
		return caches.match(request).then(function(found) {
			if (found) return found;
			if (url.pathname.indexOf('/offline/qb-') === 0) return caches.match(url.pathname);
			return Promise.reject(new Error('offline'));
		});
	}));
});

// ignore_for_file: non_constant_identifier_names, constant_identifier_names

import 'package:flutter_dotenv/flutter_dotenv.dart';

const String TMDB_API_BASE_URL = 'https://api.themoviedb.org/3';
String? _remoteTmdbApiKey;
String? _userTmdbApiKey;

/// The TMDB API key used across all metadata and search endpoints.
///
/// Precedence: a key the user entered in Settings, then the key last fetched
/// from Remote Config (`tmdb_api_key`, cached across launches by
/// `TmdbKeyStore`), then `dotenv.env['TMDB_API_KEY']` from the bundled `.env`.
String get TMDB_API_KEY =>
    normalizeTmdbKey(_userTmdbApiKey) ??
    normalizeTmdbKey(_remoteTmdbApiKey) ??
    normalizeTmdbKey(dotenv.env['TMDB_API_KEY']) ??
    '';

/// Empty quoted .env values can remain as literal quote characters in dotenv.
/// Such placeholders must not mask the private installation's valid key.
String? normalizeTmdbKey(String? value) {
  var key = value?.trim() ?? '';
  while (key.length >= 2 &&
      ((key.startsWith('"') && key.endsWith('"')) ||
          (key.startsWith("'") && key.endsWith("'")))) {
    key = key.substring(1, key.length - 1).trim();
  }
  return key.isEmpty ? null : key;
}

/// Sets the remotely provided key; blank clears it.
set TMDB_API_KEY(String value) {
  _remoteTmdbApiKey = normalizeTmdbKey(value);
}

/// The user's own TMDB key, or null to use the remote/bundled one.
String? get userTmdbApiKey => _userTmdbApiKey;
set userTmdbApiKey(String? value) {
  _userTmdbApiKey = normalizeTmdbKey(value);
}

/// RatingPosterDB free-tier key (public, rate-limited, 'poster-default' only).
/// Replace with your own key from ratingposterdb.com for higher limits.
const RPDB_API_KEY = 't0-free-rpdb';
const RPDB_BASE_URL = 'https://api.ratingposterdb.com/';
const TMDB_BASE_IMAGE_URL = 'https://image.tmdb.org/t/p/';
const String EMBED_BASE_MOVIE_URL =
    'https://www.2embed.to/embed/tmdb/movie?id=';
const String EMBED_BASE_TV_URL = 'https://www.2embed.to/embed/tmdb/tv?id=';
const String YOUTUBE_THUMBNAIL_URL = 'https://i3.ytimg.com/vi/';
const String YOUTUBE_BASE_URL = 'https://youtube.com/watch?v=';
const String FACEBOOK_BASE_URL = 'https://facebook.com/';
const String INSTAGRAM_BASE_URL = 'https://instagram.com/';
const String TWITTER_BASE_URL = 'https://twitter.com/';
const String IMDB_BASE_URL = 'https://imdb.com/title/';
const String TWOEMBED_BASE_URL = 'https://2embed.biz';
String flixquestApiUrl = dotenv.env['FLIXQUEST_API_URL']!;

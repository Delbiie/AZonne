import 'dart:async';
import '../cloud/profile_storage.dart';
import 'package:flutter/material.dart';

import '../controllers/bookmark_database_controller.dart';
import '../models/movie.dart';
import '../models/tv.dart';
import '../services/bookmark_sync_service.dart';

class BookmarkProvider extends ChangeNotifier {
  BookmarkProvider() {
    ProfileStorage.changes.addListener(_profileChanged);
    BookmarkSyncService.instance.statusNotifier.addListener(
      _onSyncStatusChanged,
    );
  }

  final MovieDatabaseController _movieDb = MovieDatabaseController();
  final TVDatabaseController _tvDb = TVDatabaseController();

  List<Movie> _movies = [];
  List<Movie> get movies => _movies;

  List<TV> _tvShows = [];
  List<TV> get tvShows => _tvShows;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  void _onSyncStatusChanged() {
    final status = BookmarkSyncService.instance.statusNotifier.value;
    if (status == SyncStatus.success) {
      fetchBookmarks();
    }
  }

  void _profileChanged() {
    _movies = [];
    _tvShows = [];
    notifyListeners();
    unawaited(fetchBookmarks());
  }

  Future<void> fetchBookmarks() =>
      ProfileStorage.run(() => _scopedFetchBookmarks());

  Future<void> _scopedFetchBookmarks() async {
    _isLoading = true;
    notifyListeners();

    try {
      final movies = await _movieDb.getMovieList();
      final series = await _tvDb.getTVList();
      if (!ProfileStorage.isCurrent) return;
      _movies = movies;
      _tvShows = series;
    } finally {
      if (ProfileStorage.isCurrent) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> addMovie(Movie movie) =>
      ProfileStorage.run(() => _scopedAddMovie(movie));

  Future<void> _scopedAddMovie(Movie movie) async {
    await _movieDb.insertMovie(movie);
    await fetchBookmarks();
    BookmarkSyncService.instance.onBookmarkChanged();
  }

  Future<void> removeMovie(int id) =>
      ProfileStorage.run(() => _scopedRemoveMovie(id));

  Future<void> _scopedRemoveMovie(int id) async {
    await _movieDb.deleteMovie(id);
    await fetchBookmarks();
    await BookmarkSyncService.instance.deleteMovieFromCloud(id);
    BookmarkSyncService.instance.onBookmarkChanged();
  }

  Future<void> addTV(TV tv) => ProfileStorage.run(() => _scopedAddTV(tv));

  Future<void> _scopedAddTV(TV tv) async {
    await _tvDb.insertTV(tv);
    await fetchBookmarks();
    BookmarkSyncService.instance.onBookmarkChanged();
  }

  Future<void> removeTV(int id) =>
      ProfileStorage.run(() => _scopedRemoveTV(id));

  Future<void> _scopedRemoveTV(int id) async {
    await _tvDb.deleteTV(id);
    await fetchBookmarks();
    await BookmarkSyncService.instance.deleteTVFromCloud(id);
    BookmarkSyncService.instance.onBookmarkChanged();
  }

  bool isMovieBookmarked(int id) {
    return _movies.any((m) => m.id == id);
  }

  bool isTVBookmarked(int id) {
    return _tvShows.any((t) => t.id == id);
  }

  @override
  void dispose() {
    ProfileStorage.changes.removeListener(_profileChanged);
    BookmarkSyncService.instance.statusNotifier.removeListener(
      _onSyncStatusChanged,
    );
    super.dispose();
  }
}

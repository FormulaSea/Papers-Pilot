import 'package:flutter/foundation.dart';

/// A request to open the question bank with some filters already set.
class BankRequest {
  final String subject;
  final String topic;
  final String status; // '', 'unseen', 'mistakes', 'bookmarked'
  final String paper;
  final String sort;
  const BankRequest({this.subject = '', this.topic = '', this.status = '', this.paper = '', this.sort = ''});
}

/// Tabs: 0 Today, 1 Practice, 2 Notes (shelf 0 = Notes, shelf 1 = IA & EE), 3 You.
/// Practice has its own tabs: 0 Questions, 1 Flashcards, 2 Packs.
class NavController extends ChangeNotifier {
  int index = 0;
  int practiceTab = 0;
  int notesShelf = 0; // 0 = Notes, 1 = IA & EE (Coursework)
  BankRequest? pendingBank;
  int? pendingNoteId;
  String? pendingNoteTopic;
  String? pendingNoteSubject;
  int packStep = 0; // 0 = choose automatically

  /// Bumps every time a tab is opened, so screens can refresh when shown again.
  int visit = 0;

  void go(int i) {
    index = i;
    visit++;
    notifyListeners();
  }

  void goPractice(int tab) {
    practiceTab = tab;
    go(1);
  }

  void setNotesShelf(int shelf) {
    notesShelf = shelf;
    go(2);
  }

  void openCoursework() => setNotesShelf(1);

  void openBank(BankRequest r) {
    pendingBank = r;
    goPractice(0);
  }

  BankRequest? takeBank() {
    final r = pendingBank;
    pendingBank = null;
    return r;
  }

  void openFlashcards() => goPractice(1);

  void openNote({int? id, String? subject, String? topic}) {
    pendingNoteId = id;
    pendingNoteSubject = subject;
    pendingNoteTopic = topic;
    notesShelf = 0;
    go(2);
  }

  /// Bumps when the search button in the tab bar is tapped; Questions focuses its search box.
  int searchRequest = 0;

  void openSearch() {
    searchRequest++;
    goPractice(0);
  }

  void openPacks({int step = 0}) {
    packStep = step;
    goPractice(2);
  }
}

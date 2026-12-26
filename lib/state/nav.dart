import 'package:flutter/foundation.dart';

/// A request to open the question bank with some filters already set.
class BankRequest {
  final String subject;
  final String topic;

  /// What to call [topic] when it is a filter key of the syllabus list.
  final String topicName;
  final String status; // '', 'unseen', 'mistakes', 'bookmarked'
  final String paper;
  final String sort;
  const BankRequest({this.subject = '', this.topic = '', this.topicName = '', this.status = '', this.paper = '', this.sort = ''});
}

/// Tabs: 0 Today, 1 Practice, 2 Notes (shelf 0 = Notes, 1 = IA & EE, 2 = Languages), 3 You, 4 Cards, 5 Class.
/// The bar shows them as Today, Questions, Cards, Notes, Class, Progress (Cards was a Practice sub-tab before 1.9.0,
/// so it got the next free number and every older number keeps its meaning).
/// Practice shows Questions (0) or the pack builder (2); 1 (the old Cards sub-tab) opens the Cards tab.
class NavController extends ChangeNotifier {
  int index = 0;
  int practiceTab = 0;
  int notesShelf = 0; // 0 = Notes, 1 = IA & EE (Coursework), 2 = Languages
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

  /// The Cards tab.
  static const int cardsTab = 4;

  /// The Class tab. The pack builder had this place in the bar before 1.13.0; it opens from Questions.
  static const int classTab = 5;

  bool _setHomework = false;

  /// The Class tab; with [setHomework] on the form that makes homework of the pack.
  void openClass({bool setHomework = false}) {
    _setHomework = setHomework;
    go(classTab);
  }

  bool takeSetHomework() {
    final r = _setHomework;
    _setHomework = false;
    return r;
  }

  void goPractice(int tab) {
    if (tab == 1) {
      go(cardsTab);
      return;
    }
    practiceTab = tab;
    go(1);
  }

  void setNotesShelf(int shelf) {
    notesShelf = shelf;
    go(2);
  }

  void openCoursework() => setNotesShelf(1);

  void openLanguages() => setNotesShelf(2);

  void openBank(BankRequest r) {
    pendingBank = r;
    goPractice(0);
  }

  BankRequest? takeBank() {
    final r = pendingBank;
    pendingBank = null;
    return r;
  }

  void openFlashcards() => go(cardsTab);

  void openNote({int? id, String? subject, String? topic}) {
    pendingNoteId = id;
    pendingNoteSubject = subject;
    pendingNoteTopic = topic;
    notesShelf = 0;
    go(2);
  }

  /// Bumps when the search button in the tab bar is tapped; Questions focuses its search box.
  int searchRequest = 0;

  /// Bumps when Notes is tapped again while open: Notes goes back to its library (the shelf of books).
  int notesLibraryRequest = 0;

  void goNotesLibrary() {
    notesShelf = 0;
    notesLibraryRequest++;
    go(2);
  }

  void openSearch() {
    searchRequest++;
    goPractice(0);
  }

  void openPacks({int step = 0}) {
    packStep = step;
    goPractice(2);
  }
}

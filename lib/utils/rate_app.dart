import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/feedback_prompt_service.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_review/in_app_review.dart';

/// Asks for a store rating after the user tapped a "rate" / "leave a review"
/// action.
///
/// On Android, iOS and macOS this opens the store's review page directly: the
/// in-app review sheets there are quota-limited (Apple: at most three times a
/// year, never again once rated) and report success even when they show
/// nothing, so a tap would silently do nothing. Elsewhere the in-app dialog
/// is requested, falling back to the store listing when it isn't available.
Future<void> requestAppRating() async {
  final review = InAppReview.instance;
  if (!_storeListingOnTap.contains(defaultTargetPlatform) && await review.isAvailable()) {
    await review.requestReview();
  } else {
    // The plugin prepends "id" itself; "id6753721284" would open ".../app/idid…", a 404.
    await review.openStoreListing(appStoreId: '6753721284', microsoftStoreId: '9NP42GS03Z26');
  }
}

const _storeListingOnTap = {TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS};

/// Asks for the native rating sheet without anybody having tapped anything —
/// the automatic prompt [FeedbackPromptService] decides the timing of.
///
/// Unlike [requestAppRating], this never falls back to opening the store
/// listing: a rider who tapped "rate" must see *something*, but throwing a
/// rider who tapped nothing out of the app and into the store is worse than
/// not asking at all. On Android that means the quota-limited in-app sheet
/// may silently show nothing — an acceptable no-op for a prompt nobody
/// asked for; the ask simply comes round again in a later launch.
///
/// Completes once the app is in the foreground ([AppLifecycleState.resumed]),
/// right away when it already is. An unknown state (nothing reported yet, as
/// on some desktops) counts as foreground.
Future<void> waitUntilAppResumed() {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) return Future.value();
  final resumed = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onResume: () {
      listener.dispose();
      if (!resumed.isCompleted) resumed.complete();
    },
  );
  return resumed.future;
}

/// Returns whether the sheet was actually requested.
Future<bool> requestAppRatingSheet() async {
  final review = InAppReview.instance;
  if (!await review.isAvailable()) return false;
  await review.requestReview();
  return true;
}

/// The automatic prompt's whole action: the native rating sheet, straight
/// up, with no in-app dialog of ours in front of it.
///
/// [FeedbackPromptService.markCompleted] only runs when the sheet was really
/// requested ([requestAppRatingSheet] returning true). The store never tells
/// us whether the rider went through with a rating — "we asked" is the most
/// we can know — but it does tell us when it showed nothing at all, and
/// burning the one-and-only ask on that would be a silent loss.
///
/// The session that makes a rider eligible usually ends with the trainer app
/// in front and BikeControl in the background, where iOS and Play silently
/// show nothing while still reporting the request — so the sheet is only
/// requested once BikeControl is back in the foreground ([untilForeground]).
Future<void> showAutomaticRatingPrompt(
  FeedbackPromptService service, {
  Future<bool> Function() requestSheet = requestAppRatingSheet,
  Future<void> Function() untilForeground = waitUntilAppResumed,
}) async {
  try {
    await untilForeground();
    if (!await requestSheet()) return;
    await service.markCompleted();
  } catch (e, s) {
    await recordError(e, s, context: 'showAutomaticRatingPrompt');
  }
}

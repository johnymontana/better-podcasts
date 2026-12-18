#!/bin/bash
set -euo pipefail
scheme=${1:?Provide the scheme}
out=${2:?Provide a result directory}
lane=${3:-isolated}
selectors=()
simulator=${4:-"iPhone 17"}
if [[ $lane == live && $scheme == RelatedPodcasts && ${TEST_RUNNER_BP_LIVE_TESTS:-} == 1 ]]; then
  selectors=(-only-testing:RelatedPodcastsTests/LiveMediaTests
             -only-testing:RelatedPodcastsUITests/NavigationTests/testAddLiveEpisodeToPlaylist)
elif [[ $lane == isolated || ( $scheme == RelatedPodcasts && $lane =~ ^(baseline|core|library)$ ) ]]; then
  if [[ $lane == baseline ]]; then
    simulator=${4:?Provide a simulator model}
    selectors=(-only-testing:RelatedPodcastsTests/LaunchBaselineTests
               -only-testing:RelatedPodcastsUITests/LaunchBaselineUITests)
    if [[ ${TEST_RUNNER_BP_RANKING_MATRIX:-} == 1 ]]; then
      selectors+=(-only-testing:RelatedPodcastsTests/SearchBenchmarkTests
                  -only-testing:RelatedPodcastsTests/HybridSearchTests/testJudgedOfflineSearch
                  -only-testing:RelatedPodcastsTests/IndexJobTests/testExpirationAndPressureKeepVerifiedAudioAndListenerState
                  -only-testing:RelatedPodcastsTests/TranscriptRecoveryTests
                  -only-testing:RelatedPodcastsTests/RankingEvaluationTests)
    fi
  elif [[ $lane == core || $lane == library ]]; then
    # One list defines both halves. New suites run in core automatically.
    library_suites=(
      ArtworkJourneyTests EpisodeMentionJourneyTests IndexPreparationTests LibraryJourneyTests LibraryReopenTests
      ManualFilterTests MixJourneyTests OfflineSwitchTests PlayerJourneyTests
      PostcardShellTests QueueRecoveryTests TripJourneyTests
    )
    filter=skip
    if [[ $lane == library ]]; then filter=only; fi
    for suite in "${library_suites[@]}"; do
      selectors+=("-${filter}-testing:RelatedPodcastsUITests/$suite")
    done
  fi
  unset TEST_RUNNER_BP_LIVE_TESTS TEST_RUNNER_BP_FAIL_PUBLISHER BP_LIVE_TESTS BP_FAIL_PUBLISHER
  unset TEST_RUNNER_BP_TEST_MODEL BP_TEST_MODEL TEST_RUNNER_BP_EVALUATE_EMBEDDINGS BP_EVALUATE_EMBEDDINGS
  unset TEST_RUNNER_BP_EVALUATE_SPEECH BP_EVALUATE_SPEECH TEST_RUNNER_BP_TEST_SPEECH BP_TEST_SPEECH
  if [[ $lane != baseline ]]; then unset TEST_RUNNER_BP_RANKING_MATRIX BP_RANKING_MATRIX; fi
  unset TEST_RUNNER_BP_TEST_MODE TEST_RUNNER_BP_TEST_LIBRARY BP_TEST_MODE BP_TEST_LIBRARY
else
  echo "Use isolated for either scheme, or core, library, baseline or live for RelatedPodcasts." >&2
  echo "The live lane requires TEST_RUNNER_BP_LIVE_TESTS=1." >&2
  exit 1
fi
mkdir -p "$out"
case "$scheme" in
  RelatedPodcasts)
    project=RelatedPodcasts.xcodeproj
    lock="$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    jq -e '.pins[] | select(.identity == "relate" and .state.version == "1.6.0" and
      .state.revision == "2b535825d8217c709bbf6ce0a199e62317afa9b7") | .state' "$lock" ||
      { echo "Missing or changed Relate 1.6.0 pin in $lock" >&2; exit 1; }
    ;;
  RelatedPodcastsDesign) project=DesignSpike/RelatedPodcastsDesign.xcodeproj ;;
  *) echo "Unknown scheme $scheme" >&2; exit 1 ;;
esac

device=$(xcrun simctl list devices available --json | jq -er --arg name "$simulator" '
  .devices["com.apple.CoreSimulator.SimRuntime.iOS-26-5"][] | select(.name == $name) | .udid') ||
  { echo "Install a $simulator simulator with iOS 26.5." >&2; exit 1; }
echo "Testing $scheme ($lane) on $simulator, iOS 26.5"
xcrun simctl bootstatus "$device" -b
bundle="$out/$scheme.xcresult"
status=0
run_tests() {
  xcodebuild -project "$project" -scheme "$scheme" \
    -destination "platform=iOS Simulator,id=$device" \
    -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
    -clonedSourcePackagesDirPath "$out/SourcePackages" -derivedDataPath "$out/DerivedData" \
    -collect-test-diagnostics never -resultBundlePath "$bundle" ${selectors[@]+"${selectors[@]}"} "$@" test
}

if [[ $lane != core && $lane != library ]]; then
  run_tests -quiet || status=$?
else
  # Stream counts while XCTest runs. pipefail preserves xcodebuild failures.
  run_tests 2>&1 | awk -v lane="$lane" '
    /^Test Case .* (passed|failed|skipped) / {
      print lane, ++count, "tests finished"
      fflush()
    }' || status=$?
fi

if [[ $lane == live && $status == 0 ]]; then
  xcrun xcresulttool get test-results summary --path "$bundle" |
    jq -e '.passedTests == 2 and .skippedTests == 0' >/dev/null || status=1
fi

if [[ $lane == library && $status == 0 ]]; then
  xcrun xcresulttool get test-results tests --path "$bundle" |
    jq -e --args '[.. | objects | select(.nodeType == "Test Case" and .result == "Passed") |
      .nodeIdentifier | split("/")[0]] | ($ARGS.positional - .) == []' "${library_suites[@]}" >/dev/null ||
    { echo "Missing a passing library UI suite" >&2; status=1; }
fi

if [[ ( $lane == isolated || $lane == core ) && $scheme == RelatedPodcasts && $status == 0 ]]; then
  xcrun xcresulttool get test-results tests --path "$bundle" |
    jq -e '[.. | objects | select(.nodeType == "Test Case" and .result == "Passed") | .nodeIdentifier] |
      index("AnswerSafetyTests/testAnswerCorpusV1()") != null and
      index("AnswerSafetyTests/testStrictGuardRejectsEvenKnownPublisherText()") != null and
      index("AnswerFallbackTests/testStrictFlightWithAnswersOffAndMissingAssets()") != null and
      any(startswith("GenerationBudgetTests/testReopenRevalidateAndInvalidateEveryRevision")) and
      any(startswith("GenerationBudgetTests/testEvictionByBytesAndPressure")) and
      any(startswith("GenerationBudgetTests/testClearPreservesAudioPositionAndPlaylists")) and
      any(startswith("GenerationBudgetTests/testNoPrivateQuestionsIntentOrInvalidSelectionCached")) and
      any(startswith("GenerationBudgetTests/testBudgetAndSingleSmallerRetry")) and
      any(startswith("GenerationBudgetTests/testDeadlineMemoryWarningOptOutClearAndLateCompletion")) and
      any(startswith("AnswerSettingsTests/testRepeatSummaryAndClearDuringLocalPlayback")) and
      any(startswith("GroundedAnswerTests/testContradictionsInjectionAndFalseClaimsKeepOriginalThread")) and
      any(startswith("GroundedAnswerTests/testFilteredNotesTranscriptAndDeletionDuringRequest")) and
      any(startswith("CitationJourneyTests/testReviewedReplyAndParentOffline")) and
      any(startswith("CitationJourneyTests/testTranscriptWithVerifiedAudioThenTextOnly")) and
      any(startswith("CitationJourneyTests/testNotesWithoutAudioAtLargeText")) and
      any(startswith("TranscriptRecoveryTests/testPlaybackPreemptsSpeechAndRecoversOnceOffline")) and
      any(startswith("TranscriptRecoveryTests/testPublisherAndGuestEvidenceOutliveMediaReplacementWithoutSpeech")) and
      any(startswith("GuestCreditTests/testDistinctShowsAliasesDuplicatesAndUnfollowAfterReopen")) and
      any(startswith("GuestCreditTests/testHostChannelMentionsAndNamesakesDoNotQualify")) and
      any(startswith("SpeechJobTests/testAutomaticSpeechIsOffUnlessExplicitlyEvaluatingOnSupportedOS")) and
      any(startswith("SpeechJobTests/testExpireReopenAndResumeOffline")) and
      any(startswith("SpeechJourneyTests/testInstallTranscribeCancelAndResumeOffline")) and
      any(startswith("IntentTests/")) and any(startswith("IntentPreviewTests/")) and
      any(startswith("LocalModelTests/")) and any(startswith("AnswerSettingsTests/")) and
      any(startswith("SimilarEpisodeTests/")) and
      any(startswith("SimilarityJourneyTests/testEvidencePlaybackRemovalAndExplicitWidening")) and
      any(startswith("SimilarityJourneyTests/testSeedActionWithUnavailableModelAtLargeText")) and
      any(startswith("HybridSearchTests/testFilteredTopOneAndDuplicateSamePostSupport")) and
      any(startswith("HybridSearchTests/testIndexedWindowRefillsPastRepeatedPassages")) and
      any(startswith("HybridSearchTests/testConcurrentRefreshKeepsOneRevision")) and
      any(startswith("HybridSearchTests/testJudgedOfflineSearch")) and
      any(startswith("EmbeddingIndexTests/testRebuildAfterTwoReopensPreservesStateAndIndex")) and
      any(startswith("EmbeddingIndexTests/testMissingLocaleAndInvalidVectorsKeepOfflineKeywordAndGraph")) and
      index("FixtureIsolationTests/testFlightGuardRejectsFixtureRequest()") != null and
      index("FlightTests/testPreparedPlaylistAcrossStrictRelaunches()") != null' >/dev/null ||
    { echo "Missing passing answer safety, fallback, generation budget, citation, transcript recovery, guest, speech, intent, local model, answer settings, similarity, hybrid search, embedding, flight or forbidden request test" >&2; status=1; }
fi

# Keep counts and test identifiers. Leave assertion contents and app output out of the log.
{
  echo "$scheme xcodebuild exit $status"
  if [[ -d $bundle ]]; then
    xcrun xcresulttool get test-results summary --path "$bundle" |
      jq -r '"Passed \(.passedTests), failed \(.failedTests), skipped \(.skippedTests), \((.finishTime - .startTime) | round)s"'
    if [[ $lane == live ]]; then
      xcrun xcresulttool get test-results summary --path "$bundle" |
        jq -r '.testFailures[]? | if (.failureText | contains("Publisher ")) then
          "Publisher unavailable or source changed" else "Investigate test or player failure" end'
      # Diagnostic only. Never emit the live assertion, publisher data or runner path.
      if [[ $status != 0 ]]; then
        xcrun xcresulttool get test-results test-details --path "$bundle" \
          --test-id 'NavigationTests/testAddLiveEpisodeToPlaylist()' 2>/dev/null |
          jq -c 'select(.testResult == "Failed") |
            [.. | objects | .sourceLocation? | objects |
              select(.filePath | endswith("/NavigationTests.swift")) | .lineNumber | numbers] |
            unique | select(length > 0) | {navigationFailureLines: .}' 2>/dev/null || true
      fi
    fi
    xcrun xcresulttool get test-results tests --path "$bundle" |
      jq -r '.. | objects | select(.nodeType == "Test Case" and .result != "Passed") |
        "\(.result) \(.nodeIdentifier)"'
  fi
} | tee "$out/$scheme.log"
if [[ $scheme == RelatedPodcasts ]]; then
  git diff --exit-code HEAD -- "$lock"
fi
exit "$status"

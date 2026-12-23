// Offline scenario validation for the pure lifecycle accounting module
// (Phase 1E directive §1: "Validate the accounting against successful, failed,
// delayed and mixed destruction scenarios"). Standalone: no engine, no UE4SS.
// Build: cl /std:c++17 /EHsc /W4 tests/accounting_test.cpp src/accounting.h -> run.
#include "../src/accounting.h"
#include <cstdio>

using namespace AleMods;

static int g_failures = 0;

static void Check(bool cond, const char* what)
{
	if (!cond)
	{
		std::printf("FAIL: %s\n", what);
		++g_failures;
	}
	else
	{
		std::printf("ok:   %s\n", what);
	}
}

static ActorRecord MakeOwned(int stage, ActorRecord::VerifyResult v, bool requested = true, bool resolved = true)
{
	ActorRecord r;
	r.fullName = L"/Game/Level.PermanentWorld.Test.Actor_" + std::to_wstring(stage);
	r.stage = stage;
	r.spawnSucceeded = true;
	r.destroyRequested = requested;
	r.resolvedAtRequest = resolved;
	r.verify = v;
	return r;
}

static ActorRecord MakeControl(ActorRecord::VerifyResult v)
{
	ActorRecord r;
	r.fullName = L"/Game/Level.PermanentWorld.Test.Control";
	r.isControl = true;
	r.spawnSucceeded = true;
	r.verify = v;
	return r;
}

int main()
{
	const ActorRecord ctrl = MakeControl(ActorRecord::VerifyResult::ResolvedSurviving);

	// 1. Successful destruction (purged): every actor gone from the name table.
	{
		std::vector<ActorRecord> recs = { ctrl };
		for (int i = 0; i < 5; ++i)
			recs.push_back(MakeOwned(i, ActorRecord::VerifyResult::Purged));
		Check(FinalVerdict(recs, true) == Verdict::PassZeroOrphan, "success/purged => PassZeroOrphan");
		const StageTally t = Tally(recs, 0);
		Check(t.spawned == 1 && t.destroyed == 1, "success/purged tally counts spawned+destroyed");
	}

	// 2. Successful destruction via finished-destroyed flags on a resolved object.
	{
		std::vector<ActorRecord> recs = { ctrl };
		for (int i = 0; i < 3; ++i)
			recs.push_back(MakeOwned(i, ActorRecord::VerifyResult::ResolvedDestroyedFlags));
		Check(FinalVerdict(recs, true) == Verdict::PassZeroOrphan, "success/flags => PassZeroOrphan");
	}

	// 3. Failed destruction (inert): requested but actor still fully alive.
	{
		std::vector<ActorRecord> recs = { ctrl };
		for (int i = 0; i < 4; ++i)
			recs.push_back(MakeOwned(i, ActorRecord::VerifyResult::ResolvedSurviving));
		Check(FinalVerdict(recs, true) == Verdict::FailOrphans, "failed/inert => FailOrphans");
		const StageTally t = Tally(recs, -1);
		// stage filter: records are stage 0..3, so -1 tally must be empty
		Check(t.spawned == 0, "stage filter excludes other stages");
	}

	// 4. Delayed destruction: begin-destroyed only — flags alone never confirm removal.
	{
		std::vector<ActorRecord> recs = { ctrl };
		for (int i = 0; i < 4; ++i)
			recs.push_back(MakeOwned(i, ActorRecord::VerifyResult::ResolvedPendingFlags));
		Check(FinalVerdict(recs, true) == Verdict::FailOrphans, "delayed/pending => FailOrphans (not a silent pass)");
	}

	// 5. Mixed outcomes: exact per-state counts.
	{
		std::vector<ActorRecord> recs = { ctrl };
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::Purged));
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::ResolvedDestroyedFlags));
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::ResolvedPendingFlags));
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::ResolvedSurviving));
		Check(FinalVerdict(recs, true) == Verdict::FailOrphans, "mixed => FailOrphans");
		const StageTally t = Tally(recs, 0);
		Check(t.spawned == 4 && t.requests == 4 && t.destroyed == 2 && t.pending == 1 && t.surviving == 1 && t.unobservable == 0,
			"mixed tally exact counts");
	}

	// 6. Unobservable evidence: a resolution failure downgrades the whole verdict.
	{
		std::vector<ActorRecord> recs = { ctrl };
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::Purged));
		recs.push_back(MakeOwned(1, ActorRecord::VerifyResult::ResolutionFailed));
		Check(FinalVerdict(recs, true) == Verdict::Inconclusive, "unobservable record => Inconclusive");
	}

	// 7. Broken control: resolver uncalibrated => never trust a PASS even if all destroyed.
	{
		std::vector<ActorRecord> recs = { MakeControl(ActorRecord::VerifyResult::Purged) };
		for (int i = 0; i < 3; ++i)
			recs.push_back(MakeOwned(i, ActorRecord::VerifyResult::Purged));
		Check(FinalVerdict(recs, false) == Verdict::Inconclusive, "control purged/uncalibrated => Inconclusive");
	}

	// 8. Request never delivered (spawn vanished before request): unobservable, not destroyed.
	{
		std::vector<ActorRecord> recs = { ctrl };
		recs.push_back(MakeOwned(0, ActorRecord::VerifyResult::NotVerified, /*requested=*/false, /*resolved=*/false));
		const StageTally t = Tally(recs, 0);
		Check(t.unobservable == 1 && t.destroyed == 0, "undelivered request => unobservable, never counted as destroyed");
		Check(FinalVerdict(recs, true) == Verdict::Inconclusive, "undelivered request => Inconclusive");
	}

	// 9. Nothing measured at all.
	{
		std::vector<ActorRecord> recs = { ctrl };
		Check(FinalVerdict(recs, true) == Verdict::Inconclusive, "no owned records => Inconclusive");
	}

	// 10. Control alive but single-actor experiment record classifies correctly.
	{
		ActorRecord r = MakeOwned(-1, ActorRecord::VerifyResult::ResolvedSurviving);
		Check(Classify(r) == LifecycleState::Surviving, "single-actor inert record => Surviving");
		r.verify = ActorRecord::VerifyResult::Purged;
		Check(Classify(r) == LifecycleState::DestroyedVerified, "single-actor purged record => DestroyedVerified");
	}

	if (g_failures == 0)
	{
		std::printf("ACCOUNTING TESTS: ALL PASS\n");
		return 0;
	}
	std::printf("ACCOUNTING TESTS: %d FAILURE(S)\n", g_failures);
	return 1;
}
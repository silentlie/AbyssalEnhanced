// Pure lifecycle accounting for the native PoC (Phase 1E directive §1).
// No engine dependencies: value-type records keyed by the captured full name,
// so no raw pointer is ever held across a settle window and nothing here can
// dangle. Independently offline-testable (tests/accounting_test.cpp).
#pragma once
#include <string>
#include <vector>

namespace AleMods
{
	// Four-way classification required by the directive, plus Spawned for actors
	// whose destruction was never requested.
	enum class LifecycleState
	{
		Spawned,            // alive; no destruction request recorded
		DestroyedVerified,  // verified removal: purged from the name table OR finished-destroyed flags
		PendingDestruction, // destruction requested; begin-destroyed observed but not finished
		Surviving,          // destruction requested; actor still fully alive at verification
		Unobservable        // evidence unavailable (request undeliverable / resolution failed)
	};

	struct ActorRecord
	{
		std::wstring fullName;           // captured while the actor was fresh (value copy, never a pointer)
		int stage = -1;                  // -1 = single-actor experiment; >= 0 = churn cycle index
		bool isControl = false;          // never destroyed; calibrates the name resolver
		bool spawnSucceeded = false;
		bool destroyRequested = false;   // K2_DestroyActor was invoked — NEVER counted as destruction itself
		bool resolvedAtRequest = false;  // re-resolution at request time found a live object

		// Verification evidence, set at the settle window via name re-resolution only.
		enum class VerifyResult
		{
			NotVerified,
			ResolvedDestroyedFlags, // finish-destroyed flag observed on a resolved live object
			ResolvedPendingFlags,   // begin-destroyed only: destruction deferred, not confirmed
			ResolvedSurviving,      // resolved with neither flag: destruction did not take
			Purged,                 // name no longer resolves: removed from the object table
			ResolutionFailed        // resolver itself misbehaved (control says it should not be trusted)
		};
		VerifyResult verify = VerifyResult::NotVerified;
	};

	inline LifecycleState Classify(const ActorRecord& r)
	{
		if (r.isControl)
			return LifecycleState::Spawned; // control must remain alive throughout
		if (!r.spawnSucceeded)
			return LifecycleState::Unobservable;
		if (!r.destroyRequested || !r.resolvedAtRequest)
			return LifecycleState::Unobservable; // request never delivered: cannot verify destruction
		switch (r.verify)
		{
		case ActorRecord::VerifyResult::Purged:                 return LifecycleState::DestroyedVerified;
		case ActorRecord::VerifyResult::ResolvedDestroyedFlags: return LifecycleState::DestroyedVerified;
		case ActorRecord::VerifyResult::ResolvedPendingFlags:   return LifecycleState::PendingDestruction;
		case ActorRecord::VerifyResult::ResolvedSurviving:      return LifecycleState::Surviving;
		default:                                                return LifecycleState::Unobservable;
		}
	}

	struct StageTally
	{
		int spawned = 0, requests = 0, destroyed = 0, pending = 0, surviving = 0, unobservable = 0;
	};

	// Per-stage tally of mod-owned (non-control) records. stage == -1 selects the
	// single-actor experiment records.
	inline StageTally Tally(const std::vector<ActorRecord>& records, int stage)
	{
		StageTally t{};
		for (const auto& r : records)
		{
			if (r.isControl || r.stage != stage)
				continue;
			++t.spawned;
			if (r.destroyRequested && r.resolvedAtRequest)
				++t.requests;
			switch (Classify(r))
			{
			case LifecycleState::DestroyedVerified: ++t.destroyed; break;
			case LifecycleState::PendingDestruction: ++t.pending; break;
			case LifecycleState::Surviving: ++t.surviving; break;
			default: ++t.unobservable; break;
			}
		}
		return t;
	}

	enum class Verdict
	{
		PassZeroOrphan, // every mod-owned actor verified destroyed; zero cumulative orphan growth
		FailOrphans,    // at least one actor survived or remains pending after the settle window
		Inconclusive    // evidence unavailable: resolver uncalibrated, unobservable records, or nothing measured
	};

	// Final acceptance verdict (§6). PASS only when every mod-owned actor is
	// verified destroyed AND the control calibrated the name resolver. Unobservable
	// evidence or a broken control => INCONCLUSIVE, never a silent pass. Pending
	// after the generous settle window counts as failure: destruction flags alone
	// never establish actual removal (§1).
	inline Verdict FinalVerdict(const std::vector<ActorRecord>& records, bool controlCalibrated)
	{
		int owned = 0, destroyed = 0, pending = 0, surviving = 0, unobservable = 0;
		for (const auto& r : records)
		{
			if (r.isControl)
				continue;
			++owned;
			switch (Classify(r))
			{
			case LifecycleState::DestroyedVerified: ++destroyed; break;
			case LifecycleState::PendingDestruction: ++pending; break;
			case LifecycleState::Surviving: ++surviving; break;
			default: ++unobservable; break;
			}
		}
		if (owned == 0)
			return Verdict::Inconclusive; // nothing was measured
		if (!controlCalibrated || unobservable > 0)
			return Verdict::Inconclusive;
		if (destroyed == owned)
			return Verdict::PassZeroOrphan;
		return Verdict::FailOrphans; // surviving>0 or pending>0 (or both)
	}
}
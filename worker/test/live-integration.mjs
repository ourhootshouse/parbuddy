#!/usr/bin/env node
// Live integration tests against the deployed ParBuddy Worker.
// Cleans up any synthetic diagnostics report it creates.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const BASE = process.env.PARBUDDY_BASE_URL || "https://parbuddy.ourhootshouse.workers.dev";
const TOKEN_FILE = process.env.DIAG_ADMIN_TOKEN_FILE || "/home/box/parbuddy-secrets/diag_admin_token";

async function run() {
  const results = [];
  async function test(name, fn) {
    const start = Date.now();
    try {
      await fn();
      results.push({ name, ok: true, ms: Date.now() - start });
      console.log(`PASS ${name} (${Date.now() - start}ms)`);
    } catch (err) {
      results.push({ name, ok: false, ms: Date.now() - start, error: String(err) });
      console.error(`FAIL ${name}: ${err}`);
    }
  }

  await test("GET /health", async () => {
    const res = await fetch(`${BASE}/health`);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
  });

  await test("GET /v1/courses?q=Pebble", async () => {
    const res = await fetch(`${BASE}/v1/courses?q=Pebble`);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.ok(Array.isArray(body.courses) && body.courses.length > 0, "expected Pebble courses");
    const pebble = body.courses.find((c) => c.id === "pebble-beach" || /pebble/i.test(c.name));
    assert.ok(pebble, "expected pebble-beach in results");
  });

  await test("GET /v1/courses/pebble-beach (with per-tee yardages)", async () => {
    const res = await fetch(`${BASE}/v1/courses/pebble-beach`);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.course.id, "pebble-beach");
    assert.equal(body.course.holes.length, 18);
    assert.ok(Array.isArray(body.course.tees) && body.course.tees.length >= 4, "expected multiple tees");
  });

  await test("GET /v1/conditions (Pebble Beach)", async () => {
    const res = await fetch(`${BASE}/v1/conditions?lat=36.5683&lon=-121.9506&greenLat=36.5698&greenLon=-121.9472`);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(typeof body.conditions.temperatureF, "number");
    assert.equal(typeof body.conditions.windSpeedMph, "number");
    assert.equal(body.conditions.source, "open-meteo");
  });

  await test("GET /v1/hazards (Pebble Beach)", async () => {
    const res = await fetch(`${BASE}/v1/hazards?lat=36.5683&lon=-121.9506&radius=900`);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.ok(Array.isArray(body.hazards), "expected hazards array");
    assert.equal(body.source, "osm");
  });

  await test("POST /v1/diagnostics + admin verify + cleanup", async () => {
    const token = readFileSync(TOKEN_FILE, "utf8").trim();
    const syntheticInstall = "live-inttest-" + Date.now();
    const upRes = await fetch(`${BASE}/v1/diagnostics`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        installId: syntheticInstall,
        reason: "manual",
        appVersion: "2.0.0",
        appBuild: "test",
        deviceModel: "integration-test",
        iosVersion: "26.0",
        glassesState: "Simulated",
        sessionState: "Running",
        inputAttachStatus: "Attached (mock)",
        checklist: [
          { id: "meta_ai", label: "Meta AI registered", ok: true, detail: "Simulated", fix: null },
        ],
        note: "synthetic integration test - safe to delete",
        events: [{ at: new Date().toISOString(), message: "integration test ping" }],
      }),
    });
    assert.equal(upRes.status, 201, "expected 201 from POST /v1/diagnostics");
    const upBody = await upRes.json();
    assert.ok(upBody.reportId, "expected reportId");

    try {
      const listRes = await fetch(`${BASE}/v1/admin/diagnostics?install=${encodeURIComponent(syntheticInstall)}&since=10m`, {
        headers: { authorization: `Bearer ${token}` },
      });
      assert.equal(listRes.status, 200);
      const listBody = await listRes.json();
      const found = listBody.reports.find((r) => r.id === upBody.reportId);
      assert.ok(found, "expected uploaded report in admin list");
    } finally {
      const delRes = await fetch(`${BASE}/v1/admin/diagnostics/${encodeURIComponent(upBody.reportId)}`, {
        method: "DELETE",
        headers: { authorization: `Bearer ${token}` },
      });
      assert.equal(delRes.status, 200, `expected cleanup DELETE 200, got ${delRes.status}`);
    }
  });

  const failed = results.filter((r) => !r.ok);
  console.log(`
Summary: ${results.length - failed.length}/${results.length} passed`);
  if (failed.length > 0) process.exit(1);
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});

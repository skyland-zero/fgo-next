-- P3 shared 基础件离线自检（zig build lua-check -- --entry dev/lua/p3_check.lua）。
-- 不触达宿主 RPC 的纯函数在此断言；依赖 H/Act/Svc 的流程函数由实机/回放覆盖。

local opts = require("shared.opts")
local popup = require("shared.popup")
local screen = require("shared.screen")
local host = require("shared.host")
local json = require("shared.json")

local fails = 0
local function report(msg)
    if host and host.call then host.call("fail", msg) end
    fails = fails + 1
end
local function eq(a, b, msg)
    if a ~= b then report(msg .. ": expected=" .. tostring(b) .. " actual=" .. tostring(a)) end
end

local M = {}

function M.run()
    eq(opts.as_int("12", 3), 12, "as_int string")
    eq(opts.as_int(" 12.9 ", 3), 12, "as_int float trunc")
    eq(opts.as_int("abc", 3), 3, "as_int invalid")
    eq(opts.as_int(nil, 3), 3, "as_int nil")
    eq(opts.as_bool("yes", false), true, "as_bool yes")
    eq(opts.as_bool("off", true), false, "as_bool off")
    eq(opts.as_bool(0, true), false, "as_bool 0")
    eq(opts.as_str("", "def"), "", "as_str keeps empty")
    eq(opts.as_non_empty_str("", "def"), "def", "as_non_empty_str empty")
    eq(opts.as_enum("b", { "a", "b" }, "a"), "b", "as_enum valid")
    eq(opts.as_enum("x", { "a", "b" }, "a"), "a", "as_enum fallback")
    eq(opts.clamp(5, 0, 3), 3, "clamp high")
    eq(popup.classify_danger_text("使用 圣晶石 续关"), "defeat_or_revive", "danger revive")
    eq(popup.classify_danger_text("体力恢复"), "ap_recovery", "danger ap")
    eq(popup.classify_danger_text("关闭"), nil, "danger none")
    eq(type(screen.is_main_interface), "function", "screen module loaded")
    eq(type(host.match), "function", "host module loaded")
    local v = json.decode('{"ok":true}')
    eq(v.ok, true, "json ok")

    local shop = require("shared.shop_plan")
    local pr = shop.parse_purchase_rules("storm_pod：２， 呼符:3; ticket:5")
    eq(#pr.errors, 0, "shop parse no errors")
    eq(#pr.rules, 3, "shop parse rule count")
    eq(pr.rules[1].key, "storm_pod", "shop parse fullwidth")
    eq(pr.rules[1].max_quantity, 2, "shop parse qty")
    local merged = shop.merge_purchase_rules({
        { key = "Storm_Pod", max_quantity = 1 },
        { key = "storm_pod", max_quantity = 4 },
        { key = "ticket", max_quantity = 5 },
    })
    eq(#merged, 2, "shop merge duplicate")
    eq(merged[1].max_quantity, 4, "shop merge max")
    local plan = shop.plan_whitelist_purchases({
        balance = 1000,
        products = {
            { key = "storm_pod", label = "风暴罐", unit_price = 10, remaining = 5, sold_out = false },
            { key = "ticket", label = "呼符", unit_price = 50, remaining = 3, sold_out = false },
            { key = "lore", label = "传承结晶", unit_price = nil, remaining = 1, sold_out = false },
        },
    }, {
        { key = "storm_pod", max_quantity = 3 },
        { key = "ticket", max_quantity = 4 },
        { key = "lore", max_quantity = 1 },
        { key = "missing", max_quantity = 1 },
    }, { max_total_cost = 120, reserve_balance = 950, already_purchased = { storm_pod = 1 } })
    eq(plan.ok, true, "shop plan ok")
    eq(plan.total_cost, 20, "shop plan total cost")
    eq(#plan.items, 4, "shop plan item count")
    eq(plan.items[1].quantity, 2, "shop plan storm_qty")
    eq(plan.items[1].reason, "planned", "shop plan storm reason")
    eq(plan.items[2].quantity, 0, "shop plan ticket budget")
    eq(plan.items[2].reason, "budget_or_balance", "shop plan ticket reason")
    eq(plan.items[3].reason, "price_unknown", "shop plan price unknown")
    eq(plan.items[4].reason, "product_not_found", "shop plan not found")
    eq(shop.plan_whitelist_purchases({ balance = nil, products = {} }, {}, {}).error, "balance_unknown", "shop plan balance unknown")
    eq(shop.month_key_from_epoch_ms(0), "1970-01", "month key epoch")
    local ledger = shop.create_empty_shop_ledger()
    ledger = shop.record_shop_purchase(ledger, "2026-12", "storm_pod", 2, 20)
    ledger = shop.record_shop_purchase(ledger, "2026-12", "storm_pod", 1, 10)
    eq(shop.get_month_ledger(ledger, "2026-12").purchased.storm_pod, 3, "shop ledger purchase")
    eq(shop.get_month_ledger(ledger, "2026-12").spent, 30, "shop ledger spent")
    local norm = shop.normalize_shop_ledger({ months = { ["2026-12"] = { purchased = { storm_pod = 3, bad = -1 }, spent = 30 }, bad = {} } })
    eq(norm.months["2026-12"].purchased.storm_pod, 3, "shop ledger normalize")
    eq(norm.months["2026-12"].purchased.bad, nil, "shop ledger normalize drop invalid")

    local storm = require("shared.storm_pod")
    eq(storm.parse_pod_count("３/9"), 3, "storm pod fullwidth slash")
    eq(storm.parse_pod_count("9"), 9, "storm pod plain")
    eq(storm.parse_pod_count("12/9"), nil, "storm pod out of range")
    local sp1 = storm.plan_budget({ held = 5, cost = "one", policy = "any", requested_runs = 3 })
    eq(sp1.allowed_runs, 3, "storm plan allowed")
    eq(sp1.remaining_pods, 2, "storm plan remaining")
    eq(storm.plan_budget({ held = 5, cost = "zero", policy = "any", requested_runs = 0 }).reason, "free_period", "storm free period")
    eq(storm.plan_budget({ held = nil, cost = "one", policy = "any", requested_runs = 1 }).reason, "pod_count_unknown", "storm unknown count")
    eq(storm.plan_budget({ held = 5, cost = "one", policy = "min_pods", min_pods = 7, requested_runs = 1 }).reason, "below_min_pods", "storm min pods")

    local ember = require("shared.ember_plan")
    eq(ember.cumulative_servant_exp(1), 0, "ember exp lv1")
    eq(ember.cumulative_servant_exp(120), ember.cumulative_servant_exp(99) + 21 * 20311500, "ember exp lv120")
    eq(ember.ember_card_exp(3, true), 10800, "ember card exp")
    eq(ember.estimate_ember_need(1, 2, 1, true).need_cards, 1, "ember need cards")
    eq(ember.parse_last_int_loose("QP 1,234 567"), 567, "ember parse last int")

    local refill = require("shared.ember_refill_plan")
    eq(refill.parse_ap_number("AP 123/140"), 123, "refill parse AP slash")
    eq(refill.parse_ap_number("行动力：5"), 5, "refill parse action power")
    eq(refill.parse_ap_number("Lv.162"), nil, "refill reject lv")
    local rp = refill.plan_ember_refill({ ap = 20, battle_ap_cost = 10, apples_left = 2, max_runs = 3, allow_apples = true })
    eq(rp.ok, true, "refill ok")
    eq(rp.runs, 3, "refill runs")
    eq(rp.spend_apples, 1, "refill apples")
    eq(refill.plan_ember_refill({ ap = nil, battle_ap_cost = 10, apples_left = 2, max_runs = 3 }).ok, false, "refill unknown ap")

    local report = require("shared.settlement_report")
    local drops = report.parse_drop_lines({ "凶骨 ×3", "龙之牙 x 2", "合计 5", "凶骨 1" })
    eq(#drops, 2, "drops count")
    eq(drops[1].name, "凶骨", "drops name")
    eq(drops[1].count, 4, "drops merged count")
    local rules = report.parse_drop_stop_rules("凶骨>=20, 龙之牙≥10")
    eq(#rules.errors, 0, "drop rules no error")
    eq(#rules.rules, 2, "drop rules count")
    eq(rules.rules[2].min_count, 10, "drop rules unicode ge")
    eq(report.evaluate_drop_stop({ ["凶骨"] = 20 }, rules.rules).stop, true, "drop stop matched")
    local merged = report.merge_report(report.create_empty_stats(), drops, "2026-12-22T00:00:00.000Z")
    eq(merged.battles, 1, "settlement merge battles")
    eq(merged.totals["凶骨"], 4, "settlement merge totals")

    local bond = require("shared.bond_stop")
    eq(#bond.parse_slots("3,1,9,abc,3"), 2, "bond parse slots")
    eq(bond.parse_slots(2)[1], 2, "bond parse number")
    local mapping = bond.map_formation_to_settlement({
        { slot = 1, occupied = true, is_support = false },
        { slot = 2, occupied = true, is_support = true },
        { slot = 3, occupied = true, is_support = false },
        { slot = 4, occupied = false, is_support = false },
    }, { 1, 3, 4 })
    eq(mapping.settlement_columns[1], 1, "bond map col 1")
    eq(mapping.settlement_columns[3], 2, "bond map col 3")
    eq(#mapping.missing_slots, 1, "bond map missing")
    eq(bond.decide_observation({ page = "normal", max_columns = { 2 }, target_columns = "all", has_more_battles = true, pending_recheck = false }).action, "stop_max", "bond stop max")
    eq(bond.decide_observation({ page = "level_up", max_columns = {}, target_columns = "all", has_more_battles = true, pending_recheck = false }).action, "defer_recheck", "bond defer")
    eq(bond.decide_observation({ page = "level_up", max_columns = {}, target_columns = "all", has_more_battles = false, pending_recheck = false }).action, "final_skip", "bond final skip")

    local phase = require("shared.story_phase")
    eq(phase.canonical_story_title("第Ⅰ章 1-2"), "i12", "story canonical roman")
    eq(phase.story_titles_fuzzy_same("abcde1", "abcde"), true, "story fuzzy suffix")
    local route = phase.create_route()
    local act = phase.phase_next(route, {
        screen = "interlude_story",
        defeat_prompt = false,
        start_confirm = nil,
        story_skip = { x = 1200, y = 40 },
        story_skip_yes = nil,
        completion_tap = nil,
        reward_continue_only = nil,
        list_visible = false,
        map_next_entry = nil,
        summary_skip = nil,
        map_start_confirm = nil,
        transition = false,
    })
    eq(act.kind, "tap", "story phase skip tap")
    eq(route.story_seen, true, "story phase route story_seen")
    eq(phase.phase_next(route, {
        screen = "ap_recovery",
        defeat_prompt = false,
        transition = false,
    }).kind, "pause", "story phase pause ap")
    return fails
end

return M

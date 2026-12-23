package main

import (
	"bytes"
	"encoding/json"
	"io"
	"math"
	"reflect"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"
)

// Swift, browsers and Go may interpret duplicate object keys differently. Refuse
// ambiguous JSON and excessive nesting before persisting an uploaded snapshot.
func uniqueJSON(data []byte) bool {
	if !utf8.Valid(data) {
		return false
	}
	d := json.NewDecoder(bytes.NewReader(data))
	var visit func(int) bool
	visit = func(depth int) bool {
		if depth > 32 {
			return false
		}
		token, err := d.Token()
		if err != nil {
			return false
		}
		delim, ok := token.(json.Delim)
		if !ok {
			return true
		}
		if delim != '{' && delim != '[' {
			return false
		}
		var keys map[string]bool
		if delim == '{' {
			keys = map[string]bool{}
		}
		for d.More() {
			if keys != nil {
				name, err := d.Token()
				key, ok := name.(string)
				if err != nil || !ok || keys[key] {
					return false
				}
				keys[key] = true
			}
			if !visit(depth + 1) {
				return false
			}
		}
		_, err = d.Token()
		return err == nil
	}
	if !visit(0) {
		return false
	}
	_, err := d.Token()
	return err == io.EOF
}

type rule func(any) bool
type fields map[string]rule
type object = map[string]any

func shape(required, optional fields) rule {
	return func(v any) bool {
		m, ok := v.(object)
		if !ok {
			return false
		}
		for name, check := range required {
			if !check(m[name]) {
				return false
			}
		}
		for name, value := range m {
			if _, ok := required[name]; ok {
				continue
			}
			check, ok := optional[name]
			if !ok || (value != nil && !check(value)) {
				return false
			}
		}
		return true
	}
}
func each(check rule) rule {
	return func(v any) bool {
		a, ok := v.([]any)
		if !ok {
			return false
		}
		for _, value := range a {
			if !check(value) {
				return false
			}
		}
		return true
	}
}
func rows(check rule) rule {
	return func(v any) bool {
		if !each(check)(v) {
			return false
		}
		seen := map[string]bool{}
		for _, value := range v.([]any) {
			key, ok := value.(object)["id"].(string)
			key = strings.ToUpper(key)
			if !ok || seen[key] {
				return false
			}
			seen[key] = true
		}
		return true
	}
}
func dict(check rule) rule {
	return func(v any) bool {
		m, ok := v.(object)
		if !ok {
			return false
		}
		for _, value := range m {
			if !check(value) {
				return false
			}
		}
		return true
	}
}
func oneOf(values ...string) rule {
	return func(v any) bool { s, ok := v.(string); return ok && slices.Contains(values, s) }
}
func matches(pattern string) rule {
	rx := regexp.MustCompile(pattern)
	return func(v any) bool { s, ok := v.(string); return ok && rx.MatchString(s) }
}
func text(v any) bool    { _, ok := v.(string); return ok }
func flag(v any) bool    { _, ok := v.(bool); return ok }
func number(v any) bool  { x, ok := v.(float64); return ok && math.Abs(x) <= 9_007_199_254_740_991 }
func integer(v any) bool { x, ok := v.(float64); return ok && number(x) && math.Trunc(x) == x }
func date(v any) bool {
	x, ok := v.(float64)
	return ok && x >= -3_187_296_000 && x <= 6_311_347_200
}

func amount(v any) bool { return integer(v) && v.(float64) >= 0 && v.(float64) <= 99_999_999_999_900 }
func intRange(low, high float64) rule {
	return func(v any) bool { return integer(v) && v.(float64) >= low && v.(float64) <= high }
}

var uuid = matches("(?i)^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$")
var channel = oneOf("支付宝", "微信", "京东支付", "美团支付", "抖音支付", "多多支付", "程支付", "Apple Pay", "云闪付 / 银联二维码", "实体刷卡", "其他支付", "渠道待核对")
var scene = oneOf("普通消费", "京东 App", "天猫 App", "抖音 App", "盒马 App / 门店", "广发指定茶咖", "华住官方渠道", "境外华住官方渠道", "境外线下", "境外线上", "内地 / 澳门合格签账")
var currency = oneOf("hkd", "cny")

// This is a positive allowlist. In particular only a card's four-digit suffix
// is accepted. Keychain items, Apple IDs, receipt fingerprints and raw images
// are never part of the network schema.
var card = shape(fields{
	"id": uuid, "bank": text, "name": text, "network": text, "expiry": text, "annualFee": text,
	"lastFour": matches("^([0-9]{4})?$"),
}, fields{"artworkID": integer, "type": oneOf("credit", "debit"), "nonCounterLimit": text, "creditLimit": text, "tailOnly": flag})

var repeatRule = shape(fields{
	"frequency": oneOf("daily", "weekly", "monthly", "yearly"), "interval": intRange(1, 100_000),
	"weekdays": each(intRange(1, 7)), "monthDays": each(intRange(-366, 366)), "weekdayOrdinals": each(intRange(-366, 366)),
	"months": each(intRange(-366, 366)), "weekOfYear": each(intRange(-366, 366)), "dayOfYear": each(intRange(-366, 366)),
	"positions": each(intRange(-366, 366)), "firstWeekday": integer,
}, fields{"count": integer, "end": date})
var schedule = shape(fields{"hasTime": flag, "repeatRules": each(repeatRule)}, fields{"date": date})
var renewal = shape(fields{
	"year": integer, "status": oneOf("confirmed", "provisional", "ongoing", "limited", "ended"),
	"summary": text, "sources": each(text),
}, nil)
var spendingRule = shape(fields{
	"period": oneOf("每月", "每年", "指定活动期"), "starts": date, "ends": date, "channels": each(channel),
	"currency": currency, "reward": text, "requiresEnrollment": flag,
}, fields{
	"amount": amount, "purchases": amount, "minimumPurchase": amount, "points": amount,
	"anyTargetSuffices": flag, "minimumForCountOnly": flag, "progressKey": text, "replacesTemplate": text,
})
var benefit = shape(fields{
	"id": uuid, "bank": text, "title": text, "details": text, "category": oneOf("年费", "消费达标", "积分", "出行", "活动", "还款", "其他"),
	"detailsEdited": flag, "localScheduleOverride": flag, "localTitleOverride": flag, "isCondensed": flag,
	"schedule": schedule, "isCompleted": flag, "progressUnit": text,
}, fields{
	"linked": flag, "cardID": uuid, "progress": number, "target": number, "reminderTitle": text, "renewal": renewal,
	"spendingRule": spendingRule, "sourceUnavailable": flag,
})

var entry = shape(fields{
	"id": uuid, "amount": amount, "currency": currency, "date": date,
	"channel": channel, "scene": scene, "counts": flag, "memo": text,
}, fields{
	"cardID": uuid, "orderAmount": amount, "bankHint": text, "reportedBy": date, "grossOnly": flag,
	"recipient": text, "paymentStatus": oneOf("paid", "planned"),
})
var checkpoint = shape(fields{"through": date, "values": dict(amount)}, fields{"includesCutoffWeek": flag})
var ledger = shape(fields{
	"entries": rows(entry), "enrolled": each(text), "remindersEnabled": func(v any) bool { return v == false },
}, fields{
	"hiddenGoalIDs": each(text), "birthdayMonth": func(v any) bool { return integer(v) && v.(float64) >= 1 && v.(float64) <= 12 },
	"manualProgress": dict(checkpoint),
})

var document = shape(fields{
	"schema": func(v any) bool { return v == float64(1) }, "cards": rows(card), "benefits": rows(benefit),
}, fields{
	"spending": ledger, "mileageComparison": comparison,
	"bankProfiles": rows(shape(fields{"id": uuid, "name": text, "notes": text}, fields{"website": matches("(?i)^https?://")})),
})

func validDocument(data []byte) bool {
	var value object

	if len(data) > maxDoc || json.Unmarshal(data, &value) != nil || !document(value) {
		return false
	}
	ids := map[string]bool{}
	for _, v := range value["cards"].([]any) {
		ids[strings.ToUpper(v.(object)["id"].(string))] = true
	}
	known := func(v any) bool { return v == nil || ids[strings.ToUpper(v.(string))] }
	for _, v := range value["benefits"].([]any) {
		if !known(v.(object)["cardID"]) {
			return false
		}
	}
	if m, ok := value["mileageComparison"].(object); ok {
		for _, v := range m["plans"].([]any) {
			plan := v.(object)
			if !known(plan["earningCardID"]) || !known(plan["redemptionCardID"]) {
				return false
			}
		}
	}
	if ledger, ok := value["spending"].(object); ok {
		total := int64(0)
		for _, v := range ledger["entries"].([]any) {
			entry := v.(object)
			if !known(entry["cardID"]) {
				return false
			}
			gross, _ := entry["orderAmount"].(float64)
			total += int64(max(gross, entry["amount"].(float64)))
			if total >= 9_007_199_254_740_991 {
				return false
			}
		}
	}
	return true
}

// A web edit cannot unlink or reschedule a connected Apple reminder or
// change a last-four suffix that represents a Keychain-backed card.
func allowedWebEdit(before, after []byte) bool {
	type link struct {
		Schedule    object
		IsCompleted bool
	}
	type locked struct {
		Reminders map[string]link
		Cards     map[string]string
	}
	protected := func(data []byte) (locked, bool) {
		var doc struct {
			Cards []struct {
				ID, LastFour string
				TailOnly     bool
			}
			Benefits []struct {
				ID          string
				Linked      bool
				Schedule    object
				IsCompleted bool
			}
		}
		m := locked{map[string]link{}, map[string]string{}}
		if data != nil && json.Unmarshal(data, &doc) != nil {
			return m, false
		}
		for _, b := range doc.Benefits {
			if b.Linked {
				m.Reminders[b.ID] = link{b.Schedule, b.IsCompleted}
			}
		}
		for _, c := range doc.Cards {
			if !c.TailOnly && c.LastFour != "" {
				m.Cards[c.ID] = c.LastFour
			}
		}
		return m, true
	}
	a, okA := protected(before)
	b, okB := protected(after)
	return okA && okB && reflect.DeepEqual(a, b)
}

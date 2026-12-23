package main

// Match Mileage.swift so an unsupported plan never replaces a readable snapshot.
var fee = shape(fields{
	"method": oneOf("刚性年费", "消费金额达标", "积分抵扣", "消费笔数达标"), "cash": number, "spend": number,
	"points": number, "copay": number, "purchaseTarget": integer, "expectedPurchases": integer,
}, fields{"qualifyingMonthCount": integer})
var earning = shape(fields{
	"basePointsPerYuan": number, "bonusMonthlyLimit": number,
	"bonusTiers": rows(shape(fields{"id": uuid, "through": number, "pointsPerYuan": number}, nil)),
}, fields{"birthdayExtraPointsPerYuan": number})
var bundle = shape(fields{
	"enabled": flag, "billing": oneOf("按月购买", "一次付费"), "price": number, "months": integer,
	"eligiblePercent": number, "extraPointsPerYuan": number, "monthlyLimit": number,
}, nil)
var redemption = shape(fields{
	"tiered": flag, "pointsPerMile": number, "firstLimit": number, "thresholdUnit": oneOf("里程", "积分"),
	"laterPointsPerMile": number, "annualMileLimit": number, "step": integer,
}, fields{
	"enabled": flag, "platform": text,
	"promotionSettings": shape(fields{"enabled": flag, "percent": number, "eligibleShare": number, "limit": number}, nil),
})
var perk = shape(fields{
	"id": uuid, "kind": oneOf("接送机", "贵宾厅（航站楼内）", "贵宾楼（独立于航站楼）", "航班延误保障", "其他权益"),
	"name": text, "uses": integer, "valuePerUse": number, "qualifyingSpend": number,
}, fields{
	"monthlySpendMinimum": number, "usageLimit": integer, "copay": number, "includedInEstimate": flag,
	"alternativeMonthlyPurchases": shape(fields{"count": integer, "minimum": number, "expectedCount": integer}, nil),
})
var hotel = shape(fields{
	"enabled": flag, "name": text, "monthlyTotal": number, "monthlyDesignated": number, "activeMonths": integer,
	"valuePerThousand": number, "baseMonthlyPoints": number,
	"tiers": rows(shape(fields{"id": uuid, "spend": number, "points": number}, nil)),
}, fields{
	"independentDesignatedReward": flag,
	"overseasSettings":            shape(fields{"minimum": number, "expectedSpend": number, "points": number}, nil),
})
var plan = shape(fields{
	"id": uuid, "title": text, "bank": text, "annualFee": fee, "earning": earning, "package": bundle,
	"redemption": redemption, "valuePerTenThousand": number, "paymentFeePercent": number,
	"perks": rows(perk), "notes": text, "sources": each(shape(fields{"title": text, "url": text}, nil)),
}, fields{
	"earningCardID": uuid, "redemptionCardID": uuid, "hotelSettings": hotel,
	"companionSettings": shape(fields{"enabled": flag, "fee": fee, "sharesQualifyingSpend": flag, "separateQualifyingSpend": number}, nil),
})
var comparison = shape(fields{"annualSpend": number, "maximumSpend": number, "plans": rows(plan)}, nil)

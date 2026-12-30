// A link and a locate request address the same content. Desk reads add a revision.
const index = { type: "integer", minimum: 0 };
export const coordinates = {
	card: { type: "string" },
	start: index,
	end: index,
	page: { type: "integer", minimum: 1 },
	from_ms: index,
	to_ms: index,
	region: { type: "array", items: { type: "number", minimum: 0, maximum: 1 }, minItems: 4, maxItems: 4 },
};
// Only the authorized drawer and the draft fixture accept these link endpoints.
export const locator = {
	type: "object",
	additionalProperties: false,
	required: ["kind", "card"],
	properties: {
		...coordinates,
		kind: { enum: ["card", "image", "text", "pdf", "media", "ink", "quiz_item"] },
		canvas_id: { type: "string", maxLength: 1024 },
		quote: { type: "string" },
		stroke_ids: { type: "array", items: { type: "string" }, minItems: 1, maxItems: 512 },
		item_index: index,
	},
};

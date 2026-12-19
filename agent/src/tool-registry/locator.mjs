// A link and a locate request address the same content. Desk reads add a revision.
const index = { type: "integer", minimum: 0 };
export const coordinates = {
 card: {type:"string"}, start:index, end:index, page:index, from_ms:index, to_ms:index,
 region:{type:"array",items:{type:"number"},minItems:4,maxItems:4},
};
export const locator = {
 type:"object", additionalProperties:false, required:["kind","card"],
 properties:{...coordinates, kind:{enum:["text","pdf","media","quiz_item","card"]},
  quote:{type:"string"}, item_index:index},
};

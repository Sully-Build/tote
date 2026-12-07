// The host's default categories (R5): checked at startTote, so a host bug
// shows as a thrown error with the field path, not as an error event after
// the helper has started. The helper checks the same rules again
// (DefaultCategoryCheck in ToteCore) and refuses a bad list whole.
import {
  ProtocolDecodeError,
  decodeDefaultCategory,
  type DefaultCategory,
} from "./protocol.generated.ts";

/** At most this many defaults; the same limit as host actions. */
export const maxDefaultCategories = 12;
/** An id's limit, in characters as a person sees them. */
export const maxDefaultCategoryIdLength = 100;
/** A name's limit after clean-up, in characters as a person sees them (CategoryName.maxLength). */
export const maxCategoryNameLength = 32;
/** Unicode scalars a cleaned name may hold (CategoryName.scalarLimit). */
const nameScalarLimit = 320;
/** Unicode scalars read before a name counts as too long (CategoryName.inputLimit). */
const nameInputLimit = 4096;

const graphemes = new Intl.Segmenter("en", { granularity: "grapheme" });
const whiteSpace = /^\p{White_Space}$/u;

function characterCount(text: string): number {
  let count = 0;
  for (const _ of graphemes.segment(text)) count += 1;
  return count;
}

/**
 * The name as the helper stores it: runs of white space become one space
 * and the ends are trimmed, as for a name the user types. `undefined` when
 * the name is too long to be used.
 */
function cleanedName(raw: string): string | undefined {
  let name = "";
  let scalars = 0;
  let read = 0;
  let pendingSpace = false;
  for (const scalar of raw) {
    read += 1;
    if (read > nameInputLimit) return undefined;
    if (whiteSpace.test(scalar)) {
      pendingSpace = name !== "";
      continue;
    }
    if (pendingSpace) {
      name += " ";
      scalars += 1;
      pendingSpace = false;
    }
    name += scalar;
    scalars += 1;
    if (scalars > nameScalarLimit) return undefined;
  }
  return characterCount(name) > maxCategoryNameLength ? undefined : name;
}

/** Thrown for a list `startTote` cannot use. `message` names the field and the rule, never the value. */
export class DefaultCategoriesError extends Error {}

/**
 * Checks the host's default categories: the schema (an unknown colour
 * fails here), then the limits the schema states in words. Returns the
 * list as decoded; the names are sent as given and cleaned by the helper.
 */
export function checkDefaultCategories(
  categories: readonly DefaultCategory[],
): DefaultCategory[] {
  if (!Array.isArray(categories))
    throw new DefaultCategoriesError("$.defaultCategories: expected an array");
  if (categories.length > maxDefaultCategories)
    throw new DefaultCategoriesError(
      `$.defaultCategories: at most ${maxDefaultCategories} defaults`,
    );
  const ids = new Set<string>();
  const names = new Set<string>();
  return categories.map((value: unknown, index) => {
    const path = `$.defaultCategories[${index}]`;
    let category: DefaultCategory;
    try {
      category = decodeDefaultCategory(value, path);
    } catch (error) {
      if (error instanceof ProtocolDecodeError)
        throw new DefaultCategoriesError(error.message);
      throw error;
    }
    if (category.id === "")
      throw new DefaultCategoriesError(`${path}.id: must not be empty`);
    if (characterCount(category.id) > maxDefaultCategoryIdLength)
      throw new DefaultCategoriesError(
        `${path}.id: at most ${maxDefaultCategoryIdLength} characters`,
      );
    if (ids.has(category.id))
      throw new DefaultCategoriesError(`${path}.id: used by an earlier default`);
    ids.add(category.id);
    const name = cleanedName(category.name);
    if (name === undefined)
      throw new DefaultCategoriesError(
        `${path}.name: at most ${maxCategoryNameLength} characters`,
      );
    if (name === "")
      throw new DefaultCategoriesError(`${path}.name: must have text`);
    // Case aside, as the helper compares names. toLowerCase is close to
    // Swift's caseInsensitiveCompare; the helper's check is the last word.
    const key = name.toLowerCase();
    if (names.has(key))
      throw new DefaultCategoriesError(`${path}.name: used by an earlier default`);
    names.add(key);
    return category;
  });
}

/**
 * Shared helpers for the record list components (contactList, caseList).
 */

/** Returns a readable message from an Apex, wire or JS error. */
export function reduceError(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error?.body?.message || error?.message || 'Unknown error';
}

/** Lightning Experience URL of a record's view page, or null when there is no Id. */
export function recordUrl(objectApiName, recordId) {
    return recordId ? `/lightning/r/${objectApiName}/${recordId}/view` : null;
}

/** Number of pages for a total, never less than 1. */
export function totalPagesFor(totalRecords, pageSize) {
    return Math.max(1, Math.ceil((totalRecords || 0) / (pageSize || 1)));
}

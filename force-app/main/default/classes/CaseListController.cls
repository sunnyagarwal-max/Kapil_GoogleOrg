/**
 * Thin @AuraEnabled entry point for the caseList LWC.
 * The work is done in CaseListService (Case rules) and PagedListQuery (shared query engine);
 * this class only turns failures into messages that are safe to show to the user.
 */
public with sharing class CaseListController {

    @TestVisible private static final String LOAD_ERROR = 'Unable to load cases. Please try again or contact your administrator.';
    @TestVisible private static final String INVALID_ID_ERROR = 'A valid Case Id is required.';

    @AuraEnabled(cacheable=true)
    public static CaseListService.CasePage getCases(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        try {
            return CaseListService.getCases(searchKey, sortBy, sortDirection, pageNumber);
        } catch (Exception e) {
            throw PagedListQuery.auraException(LOAD_ERROR, e);
        }
    }

    @AuraEnabled
    public static void deleteCase(Id caseId) {
        try {
            CaseListService.deleteCase(caseId);
        } catch (PagedListQuery.InvalidRecordException e) {
            throw PagedListQuery.auraException(INVALID_ID_ERROR, e);
        } catch (Exception e) {
            throw PagedListQuery.auraException('Unable to delete the case: ' + e.getMessage(), e);
        }
    }
}

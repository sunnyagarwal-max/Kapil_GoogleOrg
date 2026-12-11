/**
 * Thin @AuraEnabled entry point for the contactList LWC.
 * The work is done in ContactListService (Contact rules) and PagedListQuery (shared query engine);
 * this class only turns failures into messages that are safe to show to the user.
 */
public with sharing class ContactListController {

    @TestVisible private static final String LOAD_ERROR = 'Unable to load contacts. Please try again or contact your administrator.';
    @TestVisible private static final String INVALID_ID_ERROR = 'A valid Contact Id is required.';

    @AuraEnabled(cacheable=true)
    public static ContactListService.ContactPage getContacts(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        try {
            return ContactListService.getContacts(searchKey, sortBy, sortDirection, pageNumber);
        } catch (Exception e) {
            throw PagedListQuery.auraException(LOAD_ERROR, e);
        }
    }

    @AuraEnabled
    public static void deleteContact(Id contactId) {
        try {
            ContactListService.deleteContact(contactId);
        } catch (PagedListQuery.InvalidRecordException e) {
            throw PagedListQuery.auraException(INVALID_ID_ERROR, e);
        } catch (Exception e) {
            throw PagedListQuery.auraException('Unable to delete the contact: ' + e.getMessage(), e);
        }
    }
}

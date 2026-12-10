/**
 * Controller for the contactList LWC.
 * Returns a paged, searchable and sortable list of Contacts, and deletes a Contact.
 * All queries and DML run in user mode, so sharing, object and field permissions are enforced.
 */
public with sharing class ContactListController {

    @TestVisible private static final Integer PAGE_SIZE = 10;
    // SOQL OFFSET cannot exceed 2000.
    @TestVisible private static final Integer MAX_OFFSET = 2000;

    // Allowlist: LWC sort key -> SOQL field. Anything else falls back to Name.
    private static final Map<String, String> SORTABLE_FIELDS = new Map<String, String>{
        'name'        => 'Name',
        'email'       => 'Email',
        'phone'       => 'Phone',
        'title'       => 'Title',
        'accountName' => 'Account.Name',
        'ownerName'   => 'Owner.Name'
    };

    @AuraEnabled(cacheable=true)
    public static ContactPage getContacts(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        try {
            Integer page = (pageNumber == null || pageNumber < 1) ? 1 : pageNumber;
            Integer offsetValue = Math.min((page - 1) * PAGE_SIZE, MAX_OFFSET);

            String sortField = SORTABLE_FIELDS.containsKey(sortBy) ? SORTABLE_FIELDS.get(sortBy) : 'Name';
            String direction = 'desc'.equalsIgnoreCase(sortDirection) ? 'DESC' : 'ASC';

            Map<String, Object> binds = new Map<String, Object>{
                'pageSize'    => PAGE_SIZE,
                'offsetValue' => offsetValue
            };
            String whereClause = buildWhereClause(searchKey, binds);

            String query = 'SELECT Id, Name, Email, Phone, Title, AccountId, Account.Name, Owner.Name FROM Contact'
                + whereClause
                + ' ORDER BY ' + sortField + ' ' + direction + ' NULLS LAST, Id'
                + ' LIMIT :pageSize OFFSET :offsetValue';

            ContactPage result = new ContactPage();
            result.pageSize = PAGE_SIZE;
            result.totalRecords = Database.countQueryWithBinds(
                'SELECT COUNT() FROM Contact' + whereClause, binds, AccessLevel.USER_MODE
            );
            for (Contact con : Database.queryWithBinds(query, binds, AccessLevel.USER_MODE)) {
                result.records.add(new ContactWrapper(con));
            }
            return result;
        } catch (Exception e) {
            throw newAuraException('Unable to load contacts. Please try again or contact your administrator.', e);
        }
    }

    @AuraEnabled
    public static void deleteContact(Id contactId) {
        if (contactId == null || contactId.getSobjectType() != Contact.SObjectType) {
            throw newAuraException('A valid Contact Id is required.', null);
        }
        try {
            Database.delete(new Contact(Id = contactId), true, AccessLevel.USER_MODE);
        } catch (Exception e) {
            throw newAuraException('Unable to delete the contact: ' + e.getMessage(), e);
        }
    }

    private static String buildWhereClause(String searchKey, Map<String, Object> binds) {
        if (String.isBlank(searchKey)) {
            return '';
        }
        // Bind variable: the search text is never concatenated into the query, so no escaping is needed.
        binds.put('searchTerm', '%' + searchKey.trim() + '%');
        return ' WHERE (Name LIKE :searchTerm OR Email LIKE :searchTerm OR Account.Name LIKE :searchTerm)';
    }

    private static AuraHandledException newAuraException(String message, Exception cause) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message); // so the message is readable in Apex tests too
        if (cause != null) {
            System.debug(LoggingLevel.ERROR, 'ContactListController: ' + cause.getMessage());
        }
        return ex;
    }

    public class ContactPage {
        @AuraEnabled public List<ContactWrapper> records = new List<ContactWrapper>();
        @AuraEnabled public Integer totalRecords = 0;
        @AuraEnabled public Integer pageSize;
    }

    public class ContactWrapper {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String email;
        @AuraEnabled public String phone;
        @AuraEnabled public String title;
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public String ownerName;

        public ContactWrapper(Contact con) {
            id = con.Id;
            name = con.Name;
            email = con.Email;
            phone = con.Phone;
            title = con.Title;
            accountId = con.AccountId;
            accountName = con.Account?.Name;
            ownerName = con.Owner?.Name;
        }
    }
}

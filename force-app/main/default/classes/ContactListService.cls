/**
 * Contact list logic for the contactList LWC: describes the list for PagedListQuery
 * and turns the queried Contacts into rows for the datatable.
 */
public with sharing class ContactListService {

    @TestVisible
    private static final PagedListQuery.Config CONFIG = new PagedListQuery.Config('Contact')
        .withFields(new List<String>{
            'Id', 'Name', 'Email', 'Phone', 'Title', 'AccountId', 'Account.Name', 'Owner.Name'
        })
        .withSearchFields(new List<String>{ 'Name', 'Email', 'Account.Name' })
        .withSortableFields(new Map<String, String>{
            'name'        => 'Name',
            'email'       => 'Email',
            'phone'       => 'Phone',
            'title'       => 'Title',
            'accountName' => 'Account.Name',
            'ownerName'   => 'Owner.Name'
        })
        .withDefaultSort('name', 'ASC');

    public static ContactPage getContacts(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        PagedListQuery.Result result = PagedListQuery.run(CONFIG, searchKey, sortBy, sortDirection, pageNumber);

        ContactPage page = new ContactPage();
        page.totalRecords = result.totalRecords;
        page.pageSize = result.pageSize;
        page.pageNumber = result.pageNumber;
        for (SObject record : result.records) {
            page.records.add(new ContactRow((Contact) record));
        }
        return page;
    }

    public static void deleteContact(Id contactId) {
        PagedListQuery.deleteRecord(contactId, Contact.SObjectType);
    }

    public class ContactPage {
        @AuraEnabled public List<ContactRow> records = new List<ContactRow>();
        @AuraEnabled public Integer totalRecords = 0;
        @AuraEnabled public Integer pageSize;
        @AuraEnabled public Integer pageNumber;
    }

    public class ContactRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String email;
        @AuraEnabled public String phone;
        @AuraEnabled public String title;
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public String ownerName;

        public ContactRow(Contact con) {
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

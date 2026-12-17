/**
 * Case list logic for the caseList LWC: describes the list for PagedListQuery
 * and turns the queried Cases into rows for the datatable.
 *
 * Owner is not sortable: Case.Owner is polymorphic (User or Queue), and SOQL cannot ORDER BY a polymorphic field.
 */
public with sharing class CaseListService {

    @TestVisible
    private static final PagedListQuery.Config CONFIG = new PagedListQuery.Config('Case')
        .withFields(new List<String>{
            'Id', 'CaseNumber', 'Subject', 'Status', 'Priority', 'Origin', 'CreatedDate',
            'AccountId', 'Account.Name', 'ContactId', 'Contact.Name', 'Owner.Name'
        })
        .withSearchFields(new List<String>{ 'CaseNumber', 'Subject', 'Account.Name', 'Contact.Name' })
        .withSortableFields(new Map<String, String>{
            'caseNumber'  => 'CaseNumber',
            'subject'     => 'Subject',
            'status'      => 'Status',
            'priority'    => 'Priority',
            'origin'      => 'Origin',
            'accountName' => 'Account.Name',
            'contactName' => 'Contact.Name',
            'createdDate' => 'CreatedDate'
        })
        .withDefaultSort('createdDate', 'DESC');

    public static CasePage getCases(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        PagedListQuery.Result result = PagedListQuery.run(CONFIG, searchKey, sortBy, sortDirection, pageNumber);

        CasePage page = new CasePage();
        page.totalRecords = result.totalRecords;
        page.pageSize = result.pageSize;
        page.pageNumber = result.pageNumber;
        for (SObject record : result.records) {
            page.records.add(new CaseRow((Case) record));
        }
        return page;
    }

    public static void deleteCase(Id caseId) {
        PagedListQuery.deleteRecord(caseId, Case.SObjectType);
    }

    public class CasePage {
        @AuraEnabled public List<CaseRow> records = new List<CaseRow>();
        @AuraEnabled public Integer totalRecords = 0;
        @AuraEnabled public Integer pageSize;
        @AuraEnabled public Integer pageNumber;
    }

    public class CaseRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String subject;
        @AuraEnabled public String status;
        @AuraEnabled public String priority;
        @AuraEnabled public String origin;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public Id accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public Id contactId;
        @AuraEnabled public String contactName;
        @AuraEnabled public String ownerName;

        public CaseRow(Case cs) {
            id = cs.Id;
            caseNumber = cs.CaseNumber;
            subject = cs.Subject;
            status = cs.Status;
            priority = cs.Priority;
            origin = cs.Origin;
            createdDate = cs.CreatedDate;
            accountId = cs.AccountId;
            accountName = cs.Account?.Name;
            contactId = cs.ContactId;
            contactName = cs.Contact?.Name;
            ownerName = cs.Owner?.Name;
        }
    }
}

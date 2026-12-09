/**
 * Controller for the accountList LWC.
 * Returns a paged, searchable and sortable list of Accounts with related counts.
 */
public with sharing class AccountListController {

    private static final Integer PAGE_SIZE = 10;

    @AuraEnabled(cacheable=true)
    public static List<AccountWrapper> getAccounts(String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        try {
            String query = 'SELECT Id, Name, Industry, Type, Phone, AnnualRevenue, Owner.Name, CreatedDate FROM Account';
            if (String.isNotBlank(searchKey)) {
                query += ' WHERE Name LIKE \'%' + searchKey + '%\'';
            }
            query += ' ORDER BY ' + sortBy + ' ' + sortDirection;
            query += ' LIMIT ' + PAGE_SIZE + ' OFFSET ' + (pageNumber * PAGE_SIZE);

            System.debug('query'+ query);

            List<AccountWrapper> results = new List<AccountWrapper>();
            for (Account acc : Database.query(query)) {
                AccountWrapper w = new AccountWrapper();
                w.id = acc.Id;
                w.name = acc.Name;
                w.industry = acc.Industry;
                w.phone = acc.Phone;
                w.ownerName = acc.Owner.Name;
                w.revenueInK = acc.AnnualRevenue / 1000;
                w.contactCount = [SELECT COUNT() FROM Contact WHERE AccountId = :acc.Id];
                w.openOpportunityCount = [SELECT COUNT() FROM Opportunity WHERE AccountId = :acc.Id AND IsClosed = false];
                results.add(w);
            }
            return results;
        } catch (Exception queryException) {
            System.debug('Error fetching accounts: ' + queryException.getMessage());
            throw new AuraHandledException('Unable to load accounts. Please try again or contact your administrator.');
        }
    }

    @AuraEnabled(cacheable=true)
    public static Integer getTotalAccounts(String searchKey) {
        return Database.countQuery('SELECT COUNT() FROM Account WHERE Name LIKE \'%' + searchKey + '%\'');
    }

    @AuraEnabled
    public static void deleteAccount(Id accountId) {
        Account acc = [SELECT Id, name FROM Account WHERE Id = :accountId];
        System.debug('acc '+ acc);
        delete acc;
    }

    public class AccountWrapper {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String industry;
        @AuraEnabled public String phone;
        @AuraEnabled public String ownerName;
        @AuraEnabled public Decimal revenueInK;
        @AuraEnabled public Integer contactCount;
        public Integer openOpportunityCount;
    }
}

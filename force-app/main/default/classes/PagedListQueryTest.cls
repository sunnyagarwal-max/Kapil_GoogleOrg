@IsTest
private class PagedListQueryTest {

    private static PagedListQuery.Config accountConfig() {
        return new PagedListQuery.Config('Account')
            .withFields(new List<String>{ 'Id', 'Name', 'Industry' })
            .withSearchFields(new List<String>{ 'Name', 'Industry' })
            .withSortableFields(new Map<String, String>{ 'name' => 'Name', 'industry' => 'Industry' })
            .withDefaultSort('name', 'DESC')
            .withPageSize(5);
    }

    @TestSetup
    static void setupData() {
        List<Account> accounts = new List<Account>();
        for (Integer i = 0; i < 7; i++) {
            accounts.add(new Account(Name = 'PLQ Account ' + i, Industry = (i < 2 ? 'Banking' : null)));
        }
        insert accounts;
    }

    @IsTest
    static void pagesUseConfiguredPageSizeWithoutOverlap() {
        PagedListQuery.Result page1 = PagedListQuery.run(accountConfig(), '', 'name', 'asc', 1);
        PagedListQuery.Result page2 = PagedListQuery.run(accountConfig(), '', 'name', 'asc', 2);

        Assert.areEqual(5, page1.records.size());
        Assert.areEqual(2, page2.records.size());
        Assert.areEqual(7, page1.totalRecords);
        Assert.areEqual(5, page1.pageSize);
        Assert.areEqual(2, page2.pageNumber);
        Set<Id> firstIds = new Map<Id, SObject>(page1.records).keySet();
        for (SObject rec : page2.records) {
            Assert.isFalse(firstIds.contains(rec.Id), 'Pages must not overlap');
        }
    }

    @IsTest
    static void searchCoversEveryConfiguredField() {
        Assert.areEqual(1, PagedListQuery.run(accountConfig(), 'Account 3', null, null, 1).totalRecords, 'By name');
        Assert.areEqual(2, PagedListQuery.run(accountConfig(), ' Banking ', null, null, 1).totalRecords, 'By industry, trimmed');
        Assert.areEqual(0, PagedListQuery.run(accountConfig(), '\' OR Name LIKE \'%', null, null, 1).totalRecords, 'Quotes are literal');
    }

    @IsTest
    static void unknownSortAndDirectionFallBackToConfigDefaults() {
        PagedListQuery.Result result = PagedListQuery.run(accountConfig(), null, 'Name; DELETE', 'sideways', 0);
        Assert.areEqual('PLQ Account 6', ((Account) result.records[0]).Name, 'Default sort is Name DESC');
        Assert.areEqual(1, result.pageNumber, 'Page below 1 becomes page 1');

        Assert.areEqual('Name', PagedListQuery.resolveSortField(accountConfig(), null));
        Assert.areEqual('Industry', PagedListQuery.resolveSortField(accountConfig(), 'industry'));
        Assert.areEqual('ASC', PagedListQuery.resolveDirection(accountConfig(), 'ASC'));
        Assert.areEqual('DESC', PagedListQuery.resolveDirection(accountConfig(), null));
        Assert.areEqual('Id', PagedListQuery.resolveSortField(new PagedListQuery.Config('Account'), 'x'), 'No allowlist sorts by Id');
    }

    @IsTest
    static void pageBeyondOffsetLimitIsCapped() {
        PagedListQuery.Result result = PagedListQuery.run(accountConfig(), '', 'name', 'asc', 100000);
        Assert.areEqual(0, result.records.size(), 'OFFSET is capped at 2000 instead of throwing');
    }

    @IsTest
    static void deleteRecordChecksTypeAndDeletes() {
        Account acc = [SELECT Id FROM Account LIMIT 1];
        try {
            PagedListQuery.deleteRecord(acc.Id, Contact.SObjectType);
            Assert.fail('Expected InvalidRecordException');
        } catch (PagedListQuery.InvalidRecordException e) {
            Assert.isTrue(e.getMessage().contains('Contact'));
        }
        try {
            PagedListQuery.deleteRecord(null, Account.SObjectType);
            Assert.fail('Expected InvalidRecordException');
        } catch (PagedListQuery.InvalidRecordException e) {
            Assert.isNotNull(e.getMessage());
        }

        PagedListQuery.deleteRecord(acc.Id, Account.SObjectType);
        Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Id = :acc.Id]);
    }

    @IsTest
    static void auraExceptionKeepsMessage() {
        AuraHandledException ex = PagedListQuery.auraException('Friendly message', new DmlException('raw'));
        Assert.areEqual('Friendly message', ex.getMessage());
    }
}

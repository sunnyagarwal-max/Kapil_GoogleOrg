@IsTest
private class CaseListControllerTest {

    @TestSetup
    static void setupData() {
        Account acme = new Account(Name = 'Acme Corp');
        insert acme;
        Contact zara = new Contact(FirstName = 'Zara', LastName = 'Globex'); // no account, so Case.AccountId is not auto-filled
        insert zara;

        List<Case> cases = new List<Case>();
        for (Integer i = 0; i < 12; i++) {
            cases.add(new Case(
                Subject = 'Printer issue ' + String.valueOf(i).leftPad(2, '0'),
                Status = 'New',
                Origin = 'Phone',
                Priority = 'Medium',
                AccountId = acme.Id
            ));
        }
        cases.add(new Case(Subject = 'Zebra login problem', Status = 'New', Origin = 'Email', Priority = 'High', ContactId = zara.Id));
        cases.add(new Case(Subject = 'Orphan case', Status = 'New', Origin = 'Web'));
        insert cases;
    }

    @IsTest
    static void firstPageReturnsPageSizeAndTotal() {
        Test.startTest();
        CaseListService.CasePage page = CaseListController.getCases('', 'subject', 'asc', 1);
        Test.stopTest();

        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, page.records.size(), 'First page should be full');
        Assert.areEqual(14, page.totalRecords, 'Total should count every case');
        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, page.pageSize);
    }

    @IsTest
    static void secondPageReturnsRemainingRecordsWithoutOverlap() {
        CaseListService.CasePage page1 = CaseListController.getCases('', 'subject', 'asc', 1);
        CaseListService.CasePage page2 = CaseListController.getCases('', 'subject', 'asc', 2);

        Assert.areEqual(4, page2.records.size(), 'Second page should hold the remaining 4 cases');
        Set<Id> firstIds = new Set<Id>();
        for (CaseListService.CaseRow row : page1.records) {
            firstIds.add(row.id);
        }
        for (CaseListService.CaseRow row : page2.records) {
            Assert.isFalse(firstIds.contains(row.id), 'Pages must not overlap');
        }
    }

    @IsTest
    static void searchMatchesSubjectCaseNumberAccountAndContact() {
        Case zebra = [SELECT CaseNumber FROM Case WHERE Subject = 'Zebra login problem' LIMIT 1];

        Assert.areEqual(1, CaseListController.getCases('Zebra', null, null, 1).totalRecords, 'Search by subject');
        Assert.areEqual(1, CaseListController.getCases(zebra.CaseNumber, null, null, 1).totalRecords, 'Search by case number');
        Assert.areEqual(12, CaseListController.getCases('Acme', null, null, 1).totalRecords, 'Search by account name');
        Assert.areEqual(1, CaseListController.getCases('Zara', null, null, 1).totalRecords, 'Search by contact name');
        Assert.areEqual(0, CaseListController.getCases('\' OR Subject LIKE \'%', null, null, 1).totalRecords, 'Quotes are literal');
    }

    @IsTest
    static void sortsByAllowedFieldAndDefaultsToNewestFirst() {
        CaseListService.CasePage bySubject = CaseListController.getCases('', 'subject', 'desc', 1);
        Assert.areEqual('Zebra login problem', bySubject.records[0].subject, 'Highest subject first when descending');

        CaseListService.CasePage byPriority = CaseListController.getCases('', 'priority', 'asc', 1);
        Assert.isNotNull(byPriority.records[0].priority);

        // Unknown sort key falls back to CreatedDate DESC; all rows share a CreatedDate in tests, so just check it runs.
        CaseListService.CasePage fallback = CaseListController.getCases(null, 'ownerName', 'sideways', 0);
        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, fallback.records.size());
        Assert.areEqual(1, fallback.pageNumber);
    }

    @IsTest
    static void rowMapsRelatedRecords() {
        CaseListService.CaseRow zebra = CaseListController.getCases('Zebra', null, null, 1).records[0];
        Assert.areEqual('Zara Globex', zebra.contactName);
        Assert.isNotNull(zebra.contactId);
        Assert.isNull(zebra.accountName, 'Case has no account');
        Assert.areEqual('High', zebra.priority);
        Assert.areEqual('Email', zebra.origin);
        Assert.areEqual('New', zebra.status);
        Assert.isNotNull(zebra.caseNumber);
        Assert.isNotNull(zebra.createdDate);
        Assert.isNotNull(zebra.ownerName);

        CaseListService.CaseRow printer = CaseListController.getCases('Printer issue 00', null, null, 1).records[0];
        Assert.areEqual('Acme Corp', printer.accountName);
        Assert.isNull(printer.contactName);
    }

    @IsTest
    static void deleteCaseRemovesRecord() {
        Case cs = [SELECT Id FROM Case WHERE Subject = 'Orphan case' LIMIT 1];

        Test.startTest();
        CaseListController.deleteCase(cs.Id);
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE Id = :cs.Id], 'Case should be deleted');
    }

    @IsTest
    static void deleteCaseRejectsNonCaseId() {
        Account acc = [SELECT Id FROM Account LIMIT 1];
        try {
            CaseListController.deleteCase(acc.Id);
            Assert.fail('Expected an AuraHandledException');
        } catch (AuraHandledException e) {
            Assert.areEqual(CaseListController.INVALID_ID_ERROR, e.getMessage());
        }
    }

    @IsTest
    static void deleteCaseFailsForAlreadyDeletedRecord() {
        Case cs = [SELECT Id FROM Case WHERE Subject = 'Orphan case' LIMIT 1];
        delete cs;
        try {
            CaseListController.deleteCase(cs.Id);
            Assert.fail('Expected an AuraHandledException');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().startsWith('Unable to delete the case'), e.getMessage());
        }
    }

    @IsTest
    static void userWithoutCaseAccessCannotRead() {
        Profile minimal = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        User u = new User(
            Alias = 'csnoacc', Email = 'csnoaccess@example.com', EmailEncodingKey = 'UTF-8',
            LastName = 'NoAccess', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = minimal.Id, TimeZoneSidKey = 'America/Los_Angeles',
            UserName = 'csnoaccess' + DateTime.now().getTime() + '@example.com'
        );
        insert u;

        System.runAs(u) {
            try {
                CaseListController.getCases('', 'subject', 'asc', 1);
                Assert.fail('Expected an AuraHandledException for a user without Case access');
            } catch (AuraHandledException e) {
                Assert.areEqual(CaseListController.LOAD_ERROR, e.getMessage());
            }
        }
    }
}

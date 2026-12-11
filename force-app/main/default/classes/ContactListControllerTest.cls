@IsTest
private class ContactListControllerTest {

    @TestSetup
    static void setupData() {
        Account acme = new Account(Name = 'Acme Corp');
        Account globex = new Account(Name = 'Globex');
        insert new List<Account>{ acme, globex };

        List<Contact> contacts = new List<Contact>();
        for (Integer i = 0; i < 12; i++) {
            contacts.add(new Contact(
                FirstName = 'Test',
                LastName = 'Contact ' + String.valueOf(i).leftPad(2, '0'),
                Email = 'test' + i + '@example.com',
                AccountId = acme.Id
            ));
        }
        contacts.add(new Contact(FirstName = 'Zara', LastName = 'Zulu', Email = 'zara@globex.test', AccountId = globex.Id));
        contacts.add(new Contact(LastName = 'Aardvark'));
        insert contacts;
    }

    @IsTest
    static void firstPageReturnsPageSizeAndTotal() {
        Test.startTest();
        ContactListService.ContactPage page = ContactListController.getContacts('', 'name', 'asc', 1);
        Test.stopTest();

        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, page.records.size(), 'First page should be full');
        Assert.areEqual(14, page.totalRecords, 'Total should count every contact');
        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, page.pageSize);
        Assert.areEqual(1, page.pageNumber);
    }

    @IsTest
    static void secondPageReturnsRemainingRecordsWithoutOverlap() {
        ContactListService.ContactPage page1 = ContactListController.getContacts('', 'name', 'asc', 1);
        ContactListService.ContactPage page2 = ContactListController.getContacts('', 'name', 'asc', 2);

        Assert.areEqual(4, page2.records.size(), 'Second page should hold the remaining 4 contacts');
        Set<Id> firstIds = new Set<Id>();
        for (ContactListService.ContactRow row : page1.records) {
            firstIds.add(row.id);
        }
        for (ContactListService.ContactRow row : page2.records) {
            Assert.isFalse(firstIds.contains(row.id), 'Pages must not overlap');
        }
    }

    @IsTest
    static void searchMatchesNameEmailAndAccountName() {
        Assert.areEqual(1, ContactListController.getContacts('Zara', 'name', 'asc', 1).totalRecords, 'Search by name');
        Assert.areEqual(1, ContactListController.getContacts('globex.test', 'name', 'asc', 1).totalRecords, 'Search by email');
        Assert.areEqual(12, ContactListController.getContacts('Acme', 'name', 'asc', 1).totalRecords, 'Search by account name');
        Assert.areEqual(0, ContactListController.getContacts('NoSuchContact', 'name', 'asc', 1).totalRecords, 'No match');
    }

    @IsTest
    static void sortsDescendingByAllowedField() {
        ContactListService.ContactPage page = ContactListController.getContacts('', 'name', 'desc', 1);
        Assert.areEqual('Zara Zulu', page.records[0].name, 'Highest name first when descending');
    }

    @IsTest
    static void rowMapsAccountAndHandlesMissingAccount() {
        ContactListService.ContactPage page = ContactListController.getContacts('Aardvark', 'accountName', 'asc', 1);
        Assert.areEqual(1, page.records.size());
        Assert.isNull(page.records[0].accountName, 'Contact without an account has no account name');
        Assert.isNotNull(page.records[0].ownerName);

        ContactListService.ContactPage zara = ContactListController.getContacts('Zara', 'accountName', 'asc', 1);
        Assert.areEqual('Globex', zara.records[0].accountName);
        Assert.areEqual('zara@globex.test', zara.records[0].email);
    }

    @IsTest
    static void invalidSortAndPageInputsFallBackToDefaults() {
        ContactListService.ContactPage page = ContactListController.getContacts(null, 'Name; DELETE', 'sideways', 0);
        Assert.areEqual(PagedListQuery.DEFAULT_PAGE_SIZE, page.records.size(), 'Bad inputs fall back to page 1 sorted by Name');
        Assert.areEqual('Aardvark', page.records[0].name, 'Default sort is Name ascending');

        Assert.areEqual(14, ContactListController.getContacts(null, null, null, null).totalRecords);
    }

    @IsTest
    static void deleteContactRemovesRecord() {
        Contact con = [SELECT Id FROM Contact WHERE LastName = 'Aardvark' LIMIT 1];

        Test.startTest();
        ContactListController.deleteContact(con.Id);
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM Contact WHERE Id = :con.Id], 'Contact should be deleted');
    }

    @IsTest
    static void deleteContactRejectsNonContactId() {
        Account acc = [SELECT Id FROM Account LIMIT 1];
        try {
            ContactListController.deleteContact(acc.Id);
            Assert.fail('Expected an AuraHandledException');
        } catch (AuraHandledException e) {
            Assert.areEqual(ContactListController.INVALID_ID_ERROR, e.getMessage());
        }
    }

    @IsTest
    static void deleteContactFailsForAlreadyDeletedRecord() {
        Contact con = [SELECT Id FROM Contact WHERE LastName = 'Aardvark' LIMIT 1];
        delete con;
        try {
            ContactListController.deleteContact(con.Id);
            Assert.fail('Expected an AuraHandledException');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().startsWith('Unable to delete the contact'), e.getMessage());
        }
    }

    @IsTest
    static void userWithoutContactAccessCannotRead() {
        Profile minimal = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        User u = new User(
            Alias = 'clnoacc', Email = 'clnoaccess@example.com', EmailEncodingKey = 'UTF-8',
            LastName = 'NoAccess', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = minimal.Id, TimeZoneSidKey = 'America/Los_Angeles',
            UserName = 'clnoaccess' + DateTime.now().getTime() + '@example.com'
        );
        insert u;

        System.runAs(u) {
            try {
                ContactListController.getContacts('', 'name', 'asc', 1);
                Assert.fail('Expected an AuraHandledException for a user without Contact access');
            } catch (AuraHandledException e) {
                Assert.areEqual(ContactListController.LOAD_ERROR, e.getMessage());
            }
        }
    }
}

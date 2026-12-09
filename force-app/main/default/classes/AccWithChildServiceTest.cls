@IsTest
private class AccWithChildServiceTest {

    @TestSetup
    static void setup(){
        List<Account> accounts = new List<Account>{
            new Account(Name = 'Acme', Industry = 'Technology'),
            new Account(Name = 'Globex', Industry = 'Technology'),
            new Account(Name = 'Initech', Industry = 'Banking')
        };
        insert accounts;

        insert new List<Contact>{
            new Contact(FirstName = 'Ann', LastName = 'Adams', AccountId = accounts[0].Id),
            new Contact(FirstName = 'Bob', LastName = 'Brown', AccountId = accounts[0].Id),
            new Contact(FirstName = 'Cara', LastName = 'Clark', AccountId = accounts[1].Id)
        };
    }

    @IsTest
    static void returnsContactsPerAccount(){
        Map<Id, Account> accounts = new Map<Id, Account>([SELECT Id, Name FROM Account]);

        Test.startTest();
        Map<Id, List<Contact>> result = AccWithChildService.getAccountsWithContacts(accounts.keySet());
        Test.stopTest();

        System.assertEquals(3, result.size());
        for(Id accId : result.keySet()){
            String name = accounts.get(accId).Name;
            Integer expected = name == 'Acme' ? 2 : (name == 'Globex' ? 1 : 0);
            System.assertEquals(expected, result.get(accId).size(), 'Contacts for ' + name);
        }
    }

    @IsTest
    static void subqueryFiltersByIndustry(){
        Test.startTest();
        List<Account> result = AccWithChildService.getAccountsWithContactsSubquery('Technology');
        Test.stopTest();

        System.assertEquals(2, result.size());
        System.assertEquals('Acme', result[0].Name);
        System.assertEquals(2, result[0].Contacts.size());
    }

    @IsTest
    static void marksPrimaryContacts(){
        Map<Id, Account> accounts = new Map<Id, Account>([SELECT Id FROM Account]);

        Test.startTest();
        AccWithChildService.markPrimaryContacts(accounts.keySet());
        Test.stopTest();
    }
}

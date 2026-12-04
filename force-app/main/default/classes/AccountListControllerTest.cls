@isTest(SeeAllData=true)
private class AccountListControllerTest {

    @isTest
    static void testGetAccounts() {
        List<AccountListController.AccountWrapper> result =
            AccountListController.getAccounts('Test', 'Name', 'ASC', 0);
        System.debug(result);
    }

    @isTest
    static void testGetTotalAccounts() {
        Integer total = AccountListController.getTotalAccounts('Test');
        System.debug(total);
    }

    @isTest
    static void testDeleteAccount() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;
        AccountListController.deleteAccount(acc.Id);
    }
}

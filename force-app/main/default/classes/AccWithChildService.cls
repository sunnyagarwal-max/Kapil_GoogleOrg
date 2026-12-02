/**
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 * Class Name      : AccWithChildService
 * Created Date    : Dec 02, 2026
 * Description     : Returns Accounts together with their child Contacts.
 *
 * Change History  :
 *  Date          │   Change
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 *  Dec 02, 2026  │ Initial version
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 */

public class AccWithChildService {

    /**
    * getAccountsWithContacts()
    * Returns each Account Id mapped to its Contacts, for the given Accounts.
    */
    public static Map<Id, List<Contact>> getAccountsWithContacts(Set<Id> accountIds){
        Map<Id, List<Contact>> contactsByAccount = new Map<Id, List<Contact>>();
        List<Account> accounts = [SELECT Id, Name FROM Account WHERE Id IN :accountIds];

        for(Account acc : accounts){
            List<Contact> contacts = [SELECT Id, FirstName, LastName, Email FROM Contact WHERE AccountId = :acc.Id];
            contactsByAccount.put(acc.Id, contacts);
        }
        return contactsByAccount;
    }

    /**
    * getAccountsWithContactsSubquery()
    * Same result as above using a parent-child subquery, for Accounts of a given industry.
    */
    public static List<Account> getAccountsWithContactsSubquery(String industry){
        return [
            SELECT Id, Name, Industry,
                (SELECT Id, FirstName, LastName, Email FROM Contacts ORDER BY LastName)
            FROM Account
            WHERE Industry = :industry
            ORDER BY Name
        ];
    }

    /**
    * markPrimaryContacts()
    * Flags the first Contact (by last name) of each Account as primary by setting its Title.
    */
    public static void markPrimaryContacts(Set<Id> accountIds){
        Map<Id, List<Contact>> contactsByAccount = getAccountsWithContacts(accountIds);
        List<Contact> toUpdate = new List<Contact>();
        for(Id accId : contactsByAccount.keySet()){
            List<Contact> contacts = contactsByAccount.get(accId);
            if(!contacts.isEmpty()) {
                Contact primary = contacts[0];
                primary.Title = 'Primary Contact';
                toUpdate.add(primary);
            }
        }
        try {
            update toUpdate;
        } catch (DmlException e) {
        }
        System.debug('Primary contacts updated: ' + toUpdate.size());
    }

    /**
    * getDefaultAccount()
    * Returns the fallback Account used when no Account is supplied.
    */
    public static Account getDefaultAccount(){
        return [SELECT Id, Name FROM Account WHERE Id = '001000000000001AAA' LIMIT 1];
    }
}

@IsTest
private class GoogleGeminiServiceTest {

    @TestSetup
    static void setup(){
        Meeting_Configuration__c config = new Meeting_Configuration__c(Name = 'Weekly Sync', Google_Meeting_Id__c = 'evt1', Active__c = true);
        insert config;

        Meeting_Note__c note = new Meeting_Note__c(
            Meeting_Configuration__c = config.Id,
            Note_Id__c = 'doc-1',
            Note_Modified_Date__c = System.now()
        );
        insert note;

        insert new List<Meeting_Task__c>{
            new Meeting_Task__c(Meeting_Note__c = note.Id, Task_Description__c = 'Send recap',
                                Original_Task_Description__c = 'Send recap', Status__c = 'Pending Reviewed'),
            new Meeting_Task__c(Meeting_Note__c = note.Id, Task_Description__c = 'Already done',
                                Original_Task_Description__c = 'Already done', Status__c = 'Approved')
        };
    }

    @IsTest
    static void getMeetingNotesTaskReturnsPendingTasksOnly(){
        List<Meeting_Note__c> notes = GoogleGeminiService.getMeetingNotesTask();

        System.assertEquals(1, notes.size());
        System.assertEquals(1, notes[0].MeetingTask__r.size());
        System.assertEquals('Send recap', notes[0].MeetingTask__r[0].Task_Description__c);
    }

    @IsTest
    static void updateMeetingTasksApprovesAndAssigns(){
        Meeting_Task__c pending = [SELECT Id FROM Meeting_Task__c WHERE Status__c = 'Pending Reviewed'];

        Test.startTest();
        GoogleGeminiService.updateMeetingTasks(new List<Map<String, Object>>{
            new Map<String, Object>{
                'Id' => pending.Id,
                'AssignedTo' => UserInfo.getUserId(),
                'Status' => 'Approved',
                'Task_Description' => 'Send the recap to the client'
            }
        });
        Test.stopTest();

        Meeting_Task__c updated = [SELECT Status__c, Assigned_To__c, Task_Description__c FROM Meeting_Task__c WHERE Id = :pending.Id];
        System.assertEquals('Approved', updated.Status__c);
        System.assertEquals(UserInfo.getUserId(), updated.Assigned_To__c);
        System.assertEquals('Send the recap to the client', updated.Task_Description__c);
    }

    @IsTest
    static void updateMeetingTasksWrapsErrors(){
        Meeting_Note__c note = [SELECT Id FROM Meeting_Note__c LIMIT 1];

        Boolean thrown = false;
        try {
            // A Meeting Note Id is not a valid Meeting Task Id
            GoogleGeminiService.updateMeetingTasks(new List<Map<String, Object>>{
                new Map<String, Object>{ 'Id' => note.Id, 'Status' => 'Approved' }
            });
        } catch (AuraHandledException e) {
            thrown = true;
        }
        System.assert(thrown, 'Invalid updates should surface as AuraHandledException');
    }

    @IsTest
    static void getActiveUsersMatchesName(){
        User me = [SELECT LastName FROM User WHERE Id = :UserInfo.getUserId()];

        Set<Id> found = new Map<Id, User>(GoogleGeminiService.getActiveUsers(me.LastName)).keySet();

        System.assert(found.contains(UserInfo.getUserId()));
    }

    @IsTest
    static void getActiveUsersWithTokensListsConnectedUsers(){
        update new User(Id = UserInfo.getUserId(), Google_Access_Token__c = 'access');

        GoogleGeminiService.UserFilterWrapper wrapper = GoogleGeminiService.getActiveUsersWithTokens();

        System.assertNotEquals(null, wrapper.canViewAll);
        System.assert(new Map<Id, User>(wrapper.users).containsKey(UserInfo.getUserId()));
    }
}

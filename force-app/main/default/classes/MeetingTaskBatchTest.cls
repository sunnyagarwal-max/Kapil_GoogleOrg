@IsTest
private class MeetingTaskBatchTest {

    private static Meeting_Configuration__c createConfig(){
        Meeting_Configuration__c config = new Meeting_Configuration__c(
            Name = 'Weekly Sync',
            Google_Meeting_Id__c = 'evt1',
            Active__c = true,
            Frequent_Start_Date__c = Date.today().addDays(-7),
            Attendee_Emails__c = UserInfo.getUserEmail() + ', nobody@example.com'
        );
        insert config;
        return config;
    }

    @IsTest
    static void createsTasksFromSuggestedNextSteps(){
        Meeting_Configuration__c config = createConfig();
        Meeting_Note__c note = new Meeting_Note__c(Meeting_Configuration__c = config.Id, Note_Id__c = 'doc-1');
        Meeting_Note__c noteWithoutDoc = new Meeting_Note__c(Meeting_Configuration__c = config.Id);
        insert new List<Meeting_Note__c>{ note, noteWithoutDoc };
        insert new Meeting_Task__c(Meeting_Note__c = note.Id, Task_Description__c = 'Existing step',
                                   Original_Task_Description__c = 'Existing step', Status__c = 'Pending Reviewed');

        String firstName = [SELECT FirstName FROM User WHERE Id = :UserInfo.getUserId()].FirstName;
        String ownedStep = String.isNotBlank(firstName) ? '[' + firstName + '] Send the recap' : 'Send the recap';
        String doc = 'Summary\nWe met.\n\nSuggested next steps\n'
            + '- ' + ownedStep + '\n'
            + '* Existing step\n'
            + '- Book the venue\n'
            + '- Book the venue\n'
            + 'No suggested next steps were found for this meeting.\n'
            + '\nDetails\n- Not a next step';
        GoogleHttpCalloutMock mock = new GoogleHttpCalloutMock().addRoute(GoogleHttpCalloutMock.DRIVE_EXPORT, 200, doc);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        Database.executeBatch(new MeetingTaskBatch(new Set<Id>{ note.Id, noteWithoutDoc.Id }, null, config.Id), 5);
        Test.stopTest();

        Map<String, Meeting_Task__c> byDescription = new Map<String, Meeting_Task__c>();
        for(Meeting_Task__c t : [SELECT Task_Description__c, Original_Task_Description__c, Status__c, Assigned_To__c
                                 FROM Meeting_Task__c WHERE Meeting_Note__c = :note.Id]){
            byDescription.put(t.Original_Task_Description__c, t);
        }

        System.assertEquals(3, byDescription.size(), 'Existing, duplicate and "no steps" lines must not create tasks');
        System.assert(byDescription.containsKey(ownedStep));
        System.assert(byDescription.containsKey('Book the venue'));
        System.assertEquals('Pending Reviewed', byDescription.get('Book the venue').Status__c);
        if(String.isNotBlank(firstName)){
            System.assertEquals(UserInfo.getUserId(), byDescription.get(ownedStep).Assigned_To__c,
                                'Steps naming an attendee are assigned to them');
        }
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Task__c WHERE Meeting_Note__c = :noteWithoutDoc.Id]);
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Log__c]);
    }

    @IsTest
    static void logsGoogleApiErrors(){
        Meeting_Configuration__c config = createConfig();
        Meeting_Note__c note = new Meeting_Note__c(Meeting_Configuration__c = config.Id, Note_Id__c = 'doc-err');
        insert note;
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.DRIVE_EXPORT, 500, '{"error":"backendError"}'));

        Test.startTest();
        Database.executeBatch(new MeetingTaskBatch(new Set<Id>{ note.Id }, null, config.Id), 5);
        Test.stopTest();

        List<Meeting_Log__c> logs = [SELECT Error_Log__c, Meeting_Configuration__c FROM Meeting_Log__c];
        System.assertEquals(1, logs.size());
        System.assertEquals(config.Id, logs[0].Meeting_Configuration__c);
        System.assert(logs[0].Error_Log__c.contains('Google API failed for Note doc-err Status: 500'), logs[0].Error_Log__c);
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Task__c]);
    }
}

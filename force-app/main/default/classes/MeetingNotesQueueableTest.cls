@IsTest
private class MeetingNotesQueueableTest {

    private static Meeting_Configuration__c newConfig(String name, Date startDate, Date endDate){
        return new Meeting_Configuration__c(
            Name = name,
            Google_Meeting_Id__c = name.deleteWhitespace(),
            Active__c = true,
            Frequent_Start_Date__c = startDate,
            Frequent_End_Date__c = endDate,
            Attendee_Emails__c = UserInfo.getUserEmail()
        );
    }

    private static String driveFile(String id, String name){
        return '{"id":"' + id + '","name":"' + name + '",'
            + '"createdTime":"2026-10-20T04:30:00.000Z","modifiedTime":"2026-10-20T05:00:00.000Z"}';
    }

    @IsTest
    static void importsMatchingNotesAndCreatesTasks(){
        Meeting_Configuration__c config = newConfig('Weekly Sync', Date.today().addDays(-7), null);
        insert config;
        String driveList = '{"files":['
            + driveFile('doc-1', 'Weekly Sync - 2026/10/20 10:00 IST - Notes by Gemini') + ','
            + driveFile('doc-2', 'Weekly Sync review - other meeting') + ']}';
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.DRIVE_LIST, 200, driveList)
            .addRoute(GoogleHttpCalloutMock.DRIVE_EXPORT, 200, 'Suggested next steps\n- Book the venue\n'));

        Test.startTest();
        new MeetingNotesQueueable(null, null).execute(null);
        Test.stopTest();

        List<Meeting_Note__c> notes = [SELECT Note_Id__c, Note_Label__c, Meeting_Configuration__c, Note_Modified_Date__c,
                                       (SELECT Task_Description__c, Status__c FROM MeetingTask__r)
                                       FROM Meeting_Note__c];
        System.assertEquals(1, notes.size(), 'Only files named "<Config Name> -" are imported');
        System.assertEquals('doc-1', notes[0].Note_Id__c);
        System.assertEquals(config.Id, notes[0].Meeting_Configuration__c);
        System.assertEquals(Datetime.newInstanceGmt(2026, 10, 20, 5, 0, 0), notes[0].Note_Modified_Date__c);
        System.assertEquals(1, notes[0].MeetingTask__r.size());
        System.assertEquals('Book the venue', notes[0].MeetingTask__r[0].Task_Description__c);
        System.assertEquals('Pending Reviewed', notes[0].MeetingTask__r[0].Status__c);
    }

    @IsTest
    static void continuesFromLatestImportedNote(){
        Meeting_Configuration__c config = newConfig('Weekly Sync', Date.today().addDays(-7), null);
        insert config;
        insert new Meeting_Note__c(Meeting_Configuration__c = config.Id, Note_Id__c = 'doc-old',
                                   Note_Modified_Date__c = System.now().addDays(-1));
        GoogleHttpCalloutMock mock = new GoogleHttpCalloutMock().addRoute(GoogleHttpCalloutMock.DRIVE_LIST, 200, '{"files":[]}');
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        new MeetingNotesQueueable(config.Id, null).execute(null);
        Test.stopTest();

        System.assertEquals(1, mock.requestedEndpoints.size());
        System.assertEquals(1, [SELECT COUNT() FROM Meeting_Note__c]);
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Task__c]);
    }

    @IsTest
    static void driveErrorImportsNothing(){
        insert newConfig('Weekly Sync', Date.today().addDays(-7), null);
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.DRIVE_LIST, 500, '{"error":"backendError"}'));

        Test.startTest();
        new MeetingNotesQueueable(null, null).execute(null);
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Note__c]);
    }

    @IsTest
    static void deactivatesConfigPastEndDate(){
        Meeting_Configuration__c config = newConfig('Old Sync', Date.today().addDays(-30), Date.today().addDays(-1));
        insert config;

        Test.startTest();
        new MeetingNotesQueueable(null, null).execute(null);
        Test.stopTest();

        System.assertEquals(false, [SELECT Active__c FROM Meeting_Configuration__c WHERE Id = :config.Id].Active__c);
    }

    @IsTest
    static void skipsConfigWithoutStartDateAndMovesToNext(){
        Meeting_Configuration__c noStart = newConfig('No Start', null, null);
        Meeting_Configuration__c expired = newConfig('Expired Sync', Date.today().addDays(-30), Date.today().addDays(-1));
        insert new List<Meeting_Configuration__c>{ noStart, expired };
        Test.setCreatedDate(noStart.Id, System.now().addDays(-2));
        Test.setCreatedDate(expired.Id, System.now().addDays(-1));

        Test.startTest();
        new MeetingNotesQueueable(null, null).execute(null);
        Test.stopTest();

        // The chained job for the next configuration ran and deactivated it
        System.assertEquals(true, [SELECT Active__c FROM Meeting_Configuration__c WHERE Id = :noStart.Id].Active__c);
        System.assertEquals(false, [SELECT Active__c FROM Meeting_Configuration__c WHERE Id = :expired.Id].Active__c);
    }

    @IsTest
    static void doesNothingWithoutActiveConfigs(){
        Test.startTest();
        new MeetingNotesQueueable(null, null).execute(null);
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Note__c]);
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Log__c]);
    }
}

@IsTest
private class MeetingNotesSchedulerTest {

    @IsTest
    static void schedulesJob(){
        String cron = '0 0 6 * * ?';

        Test.startTest();
        String jobId = System.schedule('Meeting Notes Scheduler Test', cron, new MeetingNotesScheduler());
        Test.stopTest();

        System.assertEquals(cron, [SELECT CronExpression FROM CronTrigger WHERE Id = :jobId].CronExpression);
    }

    @IsTest
    static void executeStartsQueueableChain(){
        Test.startTest();
        new MeetingNotesScheduler().execute(null);
        Test.stopTest();

        System.assertEquals(1, [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'MeetingNotesQueueable']);
        System.assertEquals(0, [SELECT COUNT() FROM Meeting_Log__c]);
    }
}

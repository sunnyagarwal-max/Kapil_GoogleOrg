/**
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 * Class Name      : MeetingNotesScheduler
 * Author          : <YourName>
 * Created Date    : Mar 16, 2026
 * Last Modified By: <YourName>
 * Last Modified On: Mar 16, 2026
 * Description     : This class implements for......
 *  
 * Change History  :
 *  Date          │   Author     │   Change
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 *  Mar 16, 2026  │ <YourName>   │ Initial version
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 */

public with sharing class MeetingNotesScheduler implements Schedulable {
    public void execute(SchedulableContext sc) {
        try {
            // Start the queueable chain
            System.enqueueJob(new MeetingNotesQueueable(null, null));
        } catch (Exception e) {
            // Log failure if scheduler fails
            insert new Meeting_Log__c(
                Error_Log__c = 'Scheduler failed: ' + e.getMessage() + '\n' + e.getStackTraceString()
            );
        }
    }
}
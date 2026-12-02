/**
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 * Class Name      : MeetingTaskBatch
 * Author          : <YourName>
 * Created Date    : Mar 12, 2026
 * Last Modified By: <YourName>
 * Last Modified On: Mar 12, 2026
 * Description     : This class implements for......
 *  
 * Change History  :
 *  Date          │   Author     │   Change
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 *  Mar 12, 2026  │ <YourName>   │ Initial version
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 */

public class MeetingTaskBatch implements Database.Batchable<SObject>, Database.AllowsCallouts {
    private static final String GOOGLE_DRIVE_FILE_ENDPOINT = 'https://www.googleapis.com/drive/v3/files/';
    private static final String GOOGLE_EXPORT_SUFFIX = '/export?mimeType=text/plain';
    private static final Integer HTTP_TIMEOUT = 30000;

    private static final String NO_STEPS_MESSAGE = 'No suggested next steps were found for this meeting.';
    private static final String TASK_STATUS = 'Pending Reviewed';

    private static final String NEXT_STEPS_HEADER = 'Suggested next steps';

    private Set<Id> noteIds;
    private Id nextConfigId;
	private Id currentConfigId;

    public MeetingTaskBatch(Set<Id> noteIds, Id nextConfigId, Id currentConfigId){
        this.noteIds = noteIds;
        this.nextConfigId = nextConfigId;
		this.currentConfigId = currentConfigId;
    }

    /**
    * start()
    * Returns meeting notes that need to be processed in this batch.
    * Only notes belonging to the current queueable execution are fetched.
    */
    public Database.QueryLocator start(Database.BatchableContext bc){
        return Database.getQueryLocator([SELECT Id, Note_Id__c, Meeting_Configuration__r.Attendee_Emails__c 
                                         FROM Meeting_Note__c WHERE Id IN :noteIds]);
    }

    /**
    * execute()
    * Processes each Meeting Note:
    * - Calls Google Drive to fetch the meeting transcript
    * - Extracts "Suggested next steps"
    * - Prevents duplicate task creation
    * - Creates Meeting_Task__c records
    * - Logs any errors encountered
    */
    public void execute(Database.BatchableContext bc, List<Meeting_Note__c> scope){
        
        Set<String> allEmailsInScope = new Set<String>();
        for (Meeting_Note__c note : scope) {
            if (String.isNotBlank(note.Meeting_Configuration__r.Attendee_Emails__c)) {
                for (String email : note.Meeting_Configuration__r.Attendee_Emails__c.split(',')) {
                    allEmailsInScope.add(email.trim());
                }
            }
        }
    
        // 2. Bulk Query Users ONCE for the entire scope
        Map<String, User> userEmailMap = new Map<String, User>();
        if (!allEmailsInScope.isEmpty()) {
            for (User u : [SELECT Id, FirstName, Email FROM User 
                           WHERE Email IN :allEmailsInScope AND IsActive = true]) {
                userEmailMap.put(u.Email.toLowerCase(), u);
            }
        }
        
        List<User> allActiveUsers = [SELECT Id, FirstName FROM User WHERE IsActive = true 
                                     AND FirstName != null LIMIT 1000];
        
        String token;
        List<Meeting_Log__c> errorLogs = new List<Meeting_Log__c>();

        Set<Id> scopeNoteIds = new Set<Id>();
        for(Meeting_Note__c note : scope){
            scopeNoteIds.add(note.Id);
        }

        Set<String> existingTasks = new Set<String>();

        List<Meeting_Task__c> existingTaskList = [
            SELECT Id, Meeting_Note__c, Original_Task_Description__c
            FROM Meeting_Task__c
            WHERE Meeting_Note__c IN :scopeNoteIds
        ];
        if(!existingTaskList.isEmpty()){    
            for(Meeting_Task__c task : existingTaskList){
                if(task.Meeting_Note__c != null && String.isNotBlank(task.Original_Task_Description__c)){                    
                    String key = task.Meeting_Note__c + '|' + task.Original_Task_Description__c.trim().toLowerCase();
                    existingTasks.add(key);
                }
            }
        }

        try {
            token = Test.isRunningTest() ? 'dummy' : GoogleAuth.getValidAccessToken();
        } catch (Exception e) {
            errorLogs.add(new Meeting_Log__c(
                Meeting_Configuration__c = currentConfigId,
                Error_Log__c = 'Failed to retrieve Auth Token: ' + e.getMessage()
            ));
            insert errorLogs; // Persist before exiting
            return; // Cannot proceed without token
        }

        List<Meeting_Task__c> tasksToInsert = new List<Meeting_Task__c>();

        for(Meeting_Note__c note : scope){
            try {
                if(String.isBlank(note.Note_Id__c)){
                    continue;
                }

                if(Limits.getCallouts() >= Limits.getLimitCallouts()){
                    errorLogs.add(new Meeting_Log__c(
                        Meeting_Configuration__c = currentConfigId,
                        Error_Log__c = 'Callout limit reached, Note skipped: ' + note.Note_Id__c
                    ));
                    continue;
                }

                String endpoint = GOOGLE_DRIVE_FILE_ENDPOINT + note.Note_Id__c + GOOGLE_EXPORT_SUFFIX;

                HttpResponse res = makeCallout(endpoint, token);

                if(res.getStatusCode() != 200){
                    errorLogs.add(new Meeting_Log__c(
                        Meeting_Configuration__c = currentConfigId,
                        Error_Log__c = 'Google API failed for Note ' + note.Note_Id__c + ' Status: ' + res.getStatusCode()
                    ));
                }
                else {
                    List<String> steps = extractSteps(res.getBody());
                    for(String step : steps){

                        if(String.isBlank(step)){
                            continue;
                        }

                        String cleanedStep = step.trim();

                        // Skip unwanted message
                        if(cleanedStep.equalsIgnoreCase(NO_STEPS_MESSAGE)){
                            continue;
                        }
                        
                        String key = note.Id + '|' + cleanedStep.toLowerCase();

                        // Skip if already exists
                        if(existingTasks.contains(key)){
                            continue;
                        }
                         
                        Id matchedUserId = MeetingTaskHelper.getAssigneeIdByNameMatch(cleanedStep, userEmailMap, allActiveUsers);
                        tasksToInsert.add(new Meeting_Task__c(
                            Meeting_Note__c = note.Id,
                            Task_Description__c = cleanedStep,
                            Original_Task_Description__c = cleanedStep,
							Status__c = TASK_STATUS,
                            Assigned_To__c = matchedUserId
                        ));

                        // Prevent duplicates within same batch execution
                        existingTasks.add(key);
                    }
                }
            } catch(Exception e) {
                // Log generic exceptions per note
                errorLogs.add(new Meeting_Log__c(
                    Meeting_Configuration__c = currentConfigId,
                    Error_Log__c = 'Error processing Note ' + note.Note_Id__c + ': ' + e.getMessage() + '\n' + e.getStackTraceString()
                ));
            }
        }

        // Insert tasks and check for DML errors
        if(!tasksToInsert.isEmpty()){
            Database.SaveResult[] results = Database.insert(tasksToInsert, false);
            for(Integer i = 0; i < results.size(); i++){
                if(!results[i].isSuccess()){
                    String errMsg = '';
                    for(Database.Error err : results[i].getErrors()){
                        errMsg += err.getMessage() + '; ';
                    }
                    errorLogs.add(new Meeting_Log__c(
                        Meeting_Configuration__c = currentConfigId,
                        Error_Log__c = 'Failed to insert task for Note ' + tasksToInsert[i].Meeting_Note__c + ': ' + errMsg
                    ));
                }
            }
        }

        // Insert all collected error logs
        if(!errorLogs.isEmpty()){
            insert errorLogs;
        }
    }

    /**
    * finish()
    * Runs after the batch completes.
    * Enqueues the next Meeting Configuration queueable job
    * to continue processing remaining configurations.
    */
    public void finish(Database.BatchableContext bc){
        try {
            //Queue the next one
            if(nextConfigId != null){
                System.enqueueJob(new MeetingNotesQueueable(nextConfigId, null));
            }
        } catch (Exception e) {
            insert new Meeting_Log__c(
                Meeting_Configuration__c = currentConfigId,
                Error_Log__c = 'Error in finish method: ' + e.getMessage() + '\n' + e.getStackTraceString()
            );
        }
    }

    /**
    * makeCallout()
    * Performs an authenticated HTTP GET callout to Google Drive API
    * and returns the response.
    */
    private HttpResponse makeCallout(String endpoint,String token){
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('GET');
        req.setHeader('Authorization','Bearer '+token);
        req.setTimeout(HTTP_TIMEOUT);
        return new Http().send(req);
    }

    /**
    * extractSteps()
    * Parses the Google document content and extracts
    * the "Suggested next steps" section into individual task strings.
    */
    private List<String> extractSteps(String content){

        List<String> cleanedSteps = new List<String>();

        String searchPhrase = NEXT_STEPS_HEADER;
        Integer index = content.toLowerCase().indexOf(searchPhrase.toLowerCase());

        if(index != -1){
            String after = content.substring(index + searchPhrase.length()).trim();
            for(String line : after.split('\n')){
                if(String.isBlank(line) && !cleanedSteps.isEmpty()) break;
                if(String.isNotBlank(line)){
                    String cleaned = line.trim().replaceFirst('^[\\s•\\-\\*]+','');
                    if(String.isNotBlank(cleaned)){
                        cleanedSteps.add(cleaned);
                    }
                }
            }
        }

        return cleanedSteps;
    }
}
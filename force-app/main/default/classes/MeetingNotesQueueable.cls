public class MeetingNotesQueueable implements Queueable, Database.AllowsCallouts {
    private static final String GOOGLE_DOC_MIME = 'application/vnd.google-apps.document';
    private static final String GOOGLE_DRIVE_ENDPOINT = 'https://www.googleapis.com/drive/v3/files?q=';
    private static final String DATE_FORMAT = 'yyyy-MM-dd\'T\'HH:mm:ss\'Z\'';
    private static final Integer HTTP_TIMEOUT = 120000;
    private static final String FILE_SEPARATOR = ' -';
    private static final String TRASH_FILTER = 'and trashed = false';

    private Id currentConfigId;
    private DateTime chunkStartTime;

    public MeetingNotesQueueable(Id configId, DateTime startTime){
        this.currentConfigId = configId;
        this.chunkStartTime = startTime;
    }

    public void execute(QueueableContext context){

        List<Meeting_Log__c> logs = new List<Meeting_Log__c>();

        List<Meeting_Configuration__c> configs = [
            SELECT Id, Name, Frequent_Start_Date__c, Frequent_End_Date__c, One_Time_Run__c
            FROM Meeting_Configuration__c
            WHERE Active__c = TRUE
            ORDER BY CreatedDate
        ];

        if(configs.isEmpty()) return;

        Meeting_Configuration__c currentConfig;
        Meeting_Configuration__c nextConfig;

        if(currentConfigId == null){
            // Start from first config
            currentConfig = configs[0];

            if(configs.size() > 1){
                nextConfig = configs[1];
            }
        }else{
            for(Integer i = 0; i < configs.size(); i++){
                if(configs[i].Id == currentConfigId){
                    currentConfig = configs[i];

                    if(i + 1 < configs.size()){
                        nextConfig = configs[i + 1];
                    }
                    break;
                }
            }
        }

        if(currentConfig == null) return;
        
        try {
            /* -------------------------------
            VALIDATION LOGIC
            -------------------------------- */            
            Date today = Date.today();

            if (currentConfig.Frequent_Start_Date__c == null) {
                logs.add(new Meeting_Log__c(
                    Meeting_Configuration__c = currentConfig.Id,
                    Error_Log__c = 'Start Date is blank.'
                ));
                System.debug('Skipping Config ' + currentConfig.Id + ': Start Date is null.');
                moveToNext(nextConfig);
                return;
            }
            
            if(currentConfig.Frequent_End_Date__c != null){
                if (today > currentConfig.Frequent_End_Date__c) {
                    logs.add(new Meeting_Log__c(
                        Meeting_Configuration__c = currentConfig.Id,
                        Error_Log__c = 'Configuration Inactive: We are past the End Date.'
                    ));
                    System.debug('Termination: We are past the End Date.');

                    currentConfig.Active__c = false;
                    update currentConfig;

                    moveToNext(nextConfig);
                    return; 
                }
            }

            /* -------------------------------
            Date Time LOGIC
            -------------------------------- */

            DateTime overallEnd;

            Date endDate = currentConfig.Frequent_End_Date__c != null ? currentConfig.Frequent_End_Date__c : today;                        
            overallEnd = DateTime.newInstance(endDate, Time.newInstance(23,59,59,999));

            List<Meeting_Note__c> meetingNoteList = [
                SELECT Id, Note_Modified_Date__c 
                FROM Meeting_Note__c 
                WHERE Meeting_Configuration__c = :currentConfig.Id
                ORDER By Note_Modified_Date__c DESC LIMIT 1
            ];

            if(!meetingNoteList.isEmpty()) {
                if(meetingNoteList[0].Note_Modified_Date__c != null){
                    chunkStartTime = meetingNoteList[0].Note_Modified_Date__c.addSeconds(1);
                }                
            } else {
                chunkStartTime = currentConfig.Frequent_Start_Date__c;
            }

            String token = Test.isRunningTest() ? 'dummy' : GoogleAuth.getValidAccessToken();

            // AUTH CHECK
            if (String.isBlank(token)) {
                logs.add(new Meeting_Log__c(
                    Meeting_Configuration__c = currentConfig.Id,
                    Error_Log__c = 'Authentication token is blank.'
                ));
                System.debug('Authentication failed for Config: ' + currentConfig.Id);
                return;
            }

            List<Meeting_Note__c> notes = fetchNotes(currentConfig, chunkStartTime, overallEnd, token, logs);

            if(notes.isEmpty()){
                System.debug('No notes found');
                moveToNext(nextConfig);
                return;
            }

            //Database.upsert(notes, Meeting_Note__c.Fields.Note_Id__c, false);

            Database.UpsertResult[] results = Database.upsert(notes, Meeting_Note__c.Fields.Note_Id__c, false);

            Set<Id> noteIds = new Set<Id>();
            
            for(Integer i = 0; i < results.size(); i++){
                if(results[i].isSuccess()){
                    noteIds.add(results[i].getId());
                }
                else {
                    String errMsg = '';
                    for(Database.Error err : results[i].getErrors()){
                        errMsg += err.getMessage() + '; ';
                    }
                    logs.add(new Meeting_Log__c(
                        Meeting_Configuration__c = currentConfig.Id,
                        Error_Log__c = 'Failed to upsert note ' + notes[i].Note_Id__c + ': ' + errMsg
                    ));
                }
            }

            if(!noteIds.isEmpty()){
                // Pass the current config ID to the batch so it can update it when finished
                Database.executeBatch(new MeetingTaskBatch(noteIds, nextConfig != null ? nextConfig.Id : null, currentConfig.Id), 5);
            } else {
                moveToNext(nextConfig);
            }
        } catch (Exception e) {
            // Master catch block to prevent the queueable chain from dying silently
            logs.add(new Meeting_Log__c(
                Meeting_Configuration__c = currentConfig.Id,
                Error_Log__c = 'Unexpected Queueable Error: ' + e.getMessage() + '\n' + e.getStackTraceString()
            ));
            // Attempt to keep the chain alive
            moveToNext(nextConfig);
        }        

        if(!logs.isEmpty()){
            insert logs;
        }
    }

    /* --------------------------------
       GOOGLE DRIVE FETCH
    -------------------------------- */

    private List<Meeting_Note__c> fetchNotes(Meeting_Configuration__c config, DateTime start, DateTime endT, String token, List<Meeting_Log__c> logs){

        List<Meeting_Note__c> notes = new List<Meeting_Note__c>();

        try {
            if(start == null || endT == null){
                return notes;
            }

            String startStr = start.formatGmt(DATE_FORMAT);
            String endStr = endT.formatGmt(DATE_FORMAT);

            String safeConfigName = String.escapeSingleQuotes(config.Name);

            String query =
                'mimeType = \'' + GOOGLE_DOC_MIME + '\' ' +
                'and name contains \'' + safeConfigName + '\' ' +
                'and modifiedTime >= \'' + startStr + '\' ' +
                'and modifiedTime <= \'' + endStr + '\' ' +
                TRASH_FILTER;

            String endpoint = GOOGLE_DRIVE_ENDPOINT + EncodingUtil.urlEncode(query,'UTF-8') +
                '&fields=files(id,name,createdTime,modifiedTime)';

            HttpRequest req = new HttpRequest();
            req.setEndpoint(endpoint);
            req.setMethod('GET');
            req.setTimeout(HTTP_TIMEOUT);
            req.setHeader('Authorization','Bearer '+token);

            HttpResponse res = new Http().send(req);

            if(res.getStatusCode() != 200) {
                logs.add(new Meeting_Log__c(
                    Meeting_Configuration__c = config.Id,
                    Error_Log__c = res.getStatusCode() +' == '+ res.getBody()
                ));
                return notes;
            }            

            Map<String,Object> payload = (Map<String,Object>)JSON.deserializeUntyped(res.getBody());

            List<Object> files = (List<Object>)payload.get('files');

            if(files == null) {
                return notes;
            }

            for(Object obj : files){
                Map<String,Object> file = (Map<String,Object>)obj;
                
                String fileName = (String)file.get('name');
                if(fileName != null && fileName.startsWith(config.Name + FILE_SEPARATOR)){
                    String createdTime = (String)file.get('createdTime');
                    String modifiedTime = (String)file.get('modifiedTime');
    
                    DateTime noteCreatedDate;
                    DateTime noteModifiedDate;
    
                    if(createdTime != null){
                        noteCreatedDate = (DateTime)JSON.deserialize('"' + createdTime + '"', DateTime.class);
                    }
    
                    if(modifiedTime != null){
                        noteModifiedDate = (DateTime)JSON.deserialize('"' + modifiedTime + '"', DateTime.class);
                    }
    
                    notes.add(new Meeting_Note__c(
                        Note_Id__c = (String)file.get('id'),
                        Note_Label__c = fileName,
                        Meeting_Configuration__c = config.Id,
                        Note_Created_Date__c = noteCreatedDate,
                        Note_Modified_Date__c = noteModifiedDate
                    ));
                }
            }
        } catch (Exception e) {
            logs.add(new Meeting_Log__c(
                Meeting_Configuration__c = config.Id,
                Error_Log__c = 'Error in fetchNotes: ' + e.getMessage() + '\n' + e.getStackTraceString()
            ));
        }

        return notes;
    }

    private void moveToNext(Meeting_Configuration__c nextConfig){
        if(nextConfig != null){
            System.enqueueJob(new MeetingNotesQueueable(nextConfig.Id, null));
        }
    }
}
/**
 * Reusable engine for paged, searchable and sortable record lists (used by the contactList and caseList LWCs).
 *
 * Each list describes itself once in a Config (object, fields, search fields, sort allowlist, defaults).
 * Only Config values, which are developer-defined constants, are concatenated into SOQL. User input
 * (search text, page) goes in as bind variables, and the sort key is looked up in the allowlist.
 * All queries and DML run in user mode, so sharing, object and field permissions are enforced.
 */
public with sharing class PagedListQuery {

    public static final Integer DEFAULT_PAGE_SIZE = 10;
    // SOQL OFFSET cannot exceed 2000.
    public static final Integer MAX_OFFSET = 2000;

    /** Thrown when a record Id does not belong to the object the list manages. */
    public class InvalidRecordException extends Exception {}

    /** Describes one list. Build it with the fluent with* methods. */
    public class Config {
        public final String objectApiName;
        public List<String> fields = new List<String>{ 'Id' };
        public List<String> searchFields = new List<String>();
        // LWC sort key -> SOQL field.
        public Map<String, String> sortableFields = new Map<String, String>();
        public String defaultSortKey;
        public String defaultSortDirection = 'ASC';
        public Integer pageSize = DEFAULT_PAGE_SIZE;

        public Config(String objectApiName) {
            this.objectApiName = objectApiName;
        }

        public Config withFields(List<String> fields) {
            this.fields = fields;
            return this;
        }

        public Config withSearchFields(List<String> searchFields) {
            this.searchFields = searchFields;
            return this;
        }

        public Config withSortableFields(Map<String, String> sortableFields) {
            this.sortableFields = sortableFields;
            return this;
        }

        public Config withDefaultSort(String sortKey, String direction) {
            this.defaultSortKey = sortKey;
            this.defaultSortDirection = 'DESC'.equalsIgnoreCase(direction) ? 'DESC' : 'ASC';
            return this;
        }

        public Config withPageSize(Integer pageSize) {
            this.pageSize = pageSize;
            return this;
        }
    }

    /** One page of records plus the total for the same filter. */
    public class Result {
        public List<SObject> records = new List<SObject>();
        public Integer totalRecords = 0;
        public Integer pageSize;
        public Integer pageNumber;
    }

    public static Result run(Config config, String searchKey, String sortBy, String sortDirection, Integer pageNumber) {
        Integer page = (pageNumber == null || pageNumber < 1) ? 1 : pageNumber;
        Integer offsetValue = Math.min((page - 1) * config.pageSize, MAX_OFFSET);

        Map<String, Object> binds = new Map<String, Object>{
            'pageSize'    => config.pageSize,
            'offsetValue' => offsetValue
        };
        String whereClause = buildWhereClause(config, searchKey, binds);

        String query = 'SELECT ' + String.join(config.fields, ', ')
            + ' FROM ' + config.objectApiName
            + whereClause
            + ' ORDER BY ' + resolveSortField(config, sortBy) + ' ' + resolveDirection(config, sortDirection)
            + ' NULLS LAST, Id'
            + ' LIMIT :pageSize OFFSET :offsetValue';

        Result result = new Result();
        result.pageSize = config.pageSize;
        result.pageNumber = page;
        result.totalRecords = Database.countQueryWithBinds(
            'SELECT COUNT() FROM ' + config.objectApiName + whereClause, binds, AccessLevel.USER_MODE
        );
        result.records = Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
        return result;
    }

    /** Deletes one record in user mode after checking that the Id is of the expected object. */
    public static void deleteRecord(Id recordId, SObjectType expectedType) {
        if (recordId == null || recordId.getSobjectType() != expectedType) {
            throw new InvalidRecordException('Record Id is not a ' + expectedType);
        }
        SObject record = expectedType.newSObject(recordId);
        Database.delete(record, true, AccessLevel.USER_MODE);
    }

    /** Builds an AuraHandledException whose message is also readable in Apex tests. */
    public static AuraHandledException auraException(String message, Exception cause) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        if (cause != null) {
            System.debug(LoggingLevel.ERROR, message + ' | ' + cause.getTypeName() + ': ' + cause.getMessage());
        }
        return ex;
    }

    @TestVisible
    private static String resolveSortField(Config config, String sortBy) {
        if (sortBy != null && config.sortableFields.containsKey(sortBy)) {
            return config.sortableFields.get(sortBy);
        }
        return config.sortableFields.containsKey(config.defaultSortKey)
            ? config.sortableFields.get(config.defaultSortKey)
            : 'Id';
    }

    @TestVisible
    private static String resolveDirection(Config config, String sortDirection) {
        if ('asc'.equalsIgnoreCase(sortDirection)) {
            return 'ASC';
        }
        if ('desc'.equalsIgnoreCase(sortDirection)) {
            return 'DESC';
        }
        return config.defaultSortDirection;
    }

    private static String buildWhereClause(Config config, String searchKey, Map<String, Object> binds) {
        if (String.isBlank(searchKey) || config.searchFields.isEmpty()) {
            return '';
        }
        // Bind variable: the search text is never concatenated into the query, so no escaping is needed.
        binds.put('searchTerm', '%' + searchKey.trim() + '%');
        List<String> conditions = new List<String>();
        for (String field : config.searchFields) {
            conditions.add(field + ' LIKE :searchTerm');
        }
        return ' WHERE (' + String.join(conditions, ' OR ') + ')';
    }
}

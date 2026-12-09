/**
 * @description Controller for the Google OAuth2 authorization-code flow used by the Google
 * integration LWCs. Builds the consent URL, exchanges and refreshes tokens through the
 * Google_Token Named Credential (client secret resolved from the Google_OAuth External
 * Credential), and stores the per-user Google session on the User record.
 * @author Sunny Agarwal
 * @date 2026-12-02
 * @group Google Integration
 **/
 
public with sharing class GoogleAuth {
// <<<<<<< dev
// // <<<<<<< feature/accountListStory


// //     /** Google consent screen URL. The browser is redirected here (not an Apex callout), so no Named Credential is used. */
// // >>>>>>> dev
// =======

// >>>>>>> main
    private static final String AUTH_URL  = 'https://accounts.google.com/o/oauth2/v2/auth';
    /** Named Credential for Google's token endpoint (https://oauth2.googleapis.com/token). */
    private static final String TOKEN_ENDPOINT = 'callout:Google_Token';
    /** Client secret merge field, resolved by the platform at callout time so the secret never exists in Apex or metadata. */
    private static final String CLIENT_SECRET_PARAM = '&client_secret={!$Credential.Google_OAuth.client_secret}';
    /** Read-only Google scopes requested at consent: Calendar, account email and Drive. */
    private static final String SCOPE = 'https://www.googleapis.com/auth/calendar.readonly ' + 
                                        'https://www.googleapis.com/auth/userinfo.email ' + 
                                        'https://www.googleapis.com/auth/drive.readonly';

    /**
     * @description Fetches the Google Client ID from Custom Metadata. The client ID is public
     * (it appears in the consent URL); the client secret is deliberately NOT stored here and is
     * resolved only at callout time from the Google_OAuth External Credential.
     * @return Google_Token__mdt record containing the client ID.
     * @throws AuraHandledException If the integration is not configured.
     */
    private static Google_Token__mdt getMetadata() {
        Google_Token__mdt md = Google_Token__mdt.getInstance('Default');
        if (md == null || String.isBlank(md.Client_Id__c)) {
            throw new AuraHandledException('Google integration is not configured. Please contact your administrator.');
        }
        return md;
    }

    /**
     * @description Constructs the redirect URI based on the current Org domain.
     * @return String representing the OAuth callback URL.
     */
    public static String redirectUri() {
        return URL.getOrgDomainUrl().toExternalForm() + '/apex/GoogleOAuthCallback';
    }

    /**
     * @description Generates the Google Authorization URL to initiate the OAuth flow.
     * @return String The full URL for user redirection to Google consent screen.
     */
    @AuraEnabled
    public static String getAuthUrl() {
        Google_Token__mdt md = getMetadata();

        return AUTH_URL
            + '?client_id=' + EncodingUtil.urlEncode(md.Client_Id__c, 'UTF-8')
            + '&response_type=code'
            + '&scope=' + EncodingUtil.urlEncode(SCOPE, 'UTF-8')
            + '&redirect_uri=' + EncodingUtil.urlEncode(redirectUri(), 'UTF-8')
            + '&access_type=offline'
            + '&prompt=consent';
    }

    /**
     * @description Exchanges the authorization code for access and refresh tokens.
     * Updates the current User record with the new credentials.
     * @param code The authorization code returned from Google after user consent.
     * @return Map<String, Object> Success status of the operation.
     * @throws AuraHandledException If the token request fails.
     */
    @AuraEnabled
    public static Map<String, Object> requestAccessToken(String code) {
        if (String.isBlank(code)) {
            throw new AuraHandledException('The Google authorization code is missing. Please sign in with Google again.');
        }

        Google_Token__mdt md = getMetadata();

        HttpRequest req = new HttpRequest();
        req.setMethod('POST');
        req.setEndpoint(TOKEN_ENDPOINT);
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        req.setBody(
            'code=' + EncodingUtil.urlEncode(code, 'UTF-8') +
            '&client_id=' + EncodingUtil.urlEncode(md.Client_Id__c, 'UTF-8') +
            CLIENT_SECRET_PARAM +
            '&redirect_uri=' + EncodingUtil.urlEncode(redirectUri(), 'UTF-8') +
            '&grant_type=authorization_code'
        );

        HttpResponse res = new Http().send(req);

        System.debug('res '+ res);

        if (res.getStatusCode() != 200) {
            throw new AuraHandledException(res.getBody());
        }

        Map<String, Object> tokenRes =
            (Map<String, Object>) System.JSON.deserializeUntyped(res.getBody());

        String accessToken  = (String) tokenRes.get('access_token');
        String refreshToken = (String) tokenRes.get('refresh_token');
        String idToken      = (String) tokenRes.get('id_token');
        Integer expiresIn   = Integer.valueOf(String.valueOf(tokenRes.get('expires_in')));

        String email = extractEmailFromIdToken(idToken);

        update as user new User(
            Id = UserInfo.getUserId(),
            Google_Access_Token__c  = accessToken,
            Google_Refresh_Token__c = refreshToken,
            Google_Token_Expiry__c  = System.now().addSeconds(expiresIn),
            Google_User_Email__c    = email
        );
        return new Map<String, Object>{ 'success' => true };
    }

    /**
     * @description Access token returned by getValidAccessToken(). Carries the expiry and a
     * refreshed flag so the caller can save a refreshed token with persistRefreshedToken()
     * after all its Google callouts are done (DML before a callout causes "uncommitted work pending").
     */
    public class TokenResult {
        /** The access token to send as the Bearer token on Google API callouts. */
        public String accessToken { get; private set; }
        /** When the access token expires. */
        public Datetime expiresAt { get; private set; }
        /** True when the token was just obtained from Google and has not been saved yet. */
        public Boolean wasRefreshed { get; private set; }

        /**
         * @description Creates a token result.
         * @param accessToken The access token.
         * @param expiresAt When the access token expires.
         * @param wasRefreshed Whether the token was refreshed in this transaction and still needs saving.
         */
        public TokenResult(String accessToken, Datetime expiresAt, Boolean wasRefreshed) {
            this.accessToken = accessToken;
            this.expiresAt = expiresAt;
            this.wasRefreshed = wasRefreshed;
        }
    }

    /**
     * @description Returns a usable Google access token for the current user. If the stored token
     * is missing or about to expire, a new one is obtained from Google via callout. No DML is
     * performed, so the caller can make further Google callouts in the same transaction.
     * The caller must pass the result to persistRefreshedToken() after its last callout.
     * @return TokenResult The access token, its expiry, and whether it was refreshed.
     * @throws AuraHandledException If the token must be refreshed and the refresh fails.
     */
    public static TokenResult getValidAccessToken() {

        User u = [
            SELECT Google_Token_Expiry__c, Google_Access_Token__c, Google_Refresh_Token__c
            FROM User
            WHERE Id = :UserInfo.getUserId()
            WITH USER_MODE
            LIMIT 1
        ];

        if (u.Google_Access_Token__c != null &&
            u.Google_Token_Expiry__c > System.now().addSeconds(30)) {
            return new TokenResult(u.Google_Access_Token__c, u.Google_Token_Expiry__c, false);
        }
        return refreshAccessToken(u.Google_Refresh_Token__c);
    }

    /**
     * @description Calls the Google token endpoint to get a new access token using a refresh token.
     * Performs a callout only and no DML, so it is safe before other callouts in the same
     * transaction. Save the result with persistRefreshedToken() after the last callout.
     * @param refreshToken The stored refresh token for the user.
     * @return TokenResult The new access token and its expiry, flagged as refreshed.
     * @throws AuraHandledException If no refresh token is stored or the refresh request fails.
     */
    private static TokenResult refreshAccessToken(String refreshToken) {
        if (String.isBlank(refreshToken)) {
            throw new AuraHandledException('No refresh token available. Please login again.');
        }
    
        Google_Token__mdt md = getMetadata();
        HttpRequest req = new HttpRequest();
        req.setMethod('POST');
        req.setEndpoint(TOKEN_ENDPOINT);
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        req.setBody(
            'refresh_token=' + EncodingUtil.urlEncode(refreshToken, 'UTF-8') +
            '&client_id=' + EncodingUtil.urlEncode(md.Client_Id__c, 'UTF-8') +
            CLIENT_SECRET_PARAM +
            '&grant_type=refresh_token'
        );
    
        HttpResponse res = new Http().send(req);
    
        if (res.getStatusCode() != 200) {
            throw new AuraHandledException('Refresh failed: ' + res.getBody());
        }
    
        Map<String, Object> tokenRes = (Map<String, Object>) System.JSON.deserializeUntyped(res.getBody());
        String newAccess = (String) tokenRes.get('access_token');
        Integer expiresIn = Integer.valueOf(String.valueOf(tokenRes.get('expires_in')));
    
        return new TokenResult(newAccess, System.now().addSeconds(expiresIn), true);
    }

    /**
     * @description Saves a refreshed access token on the current User. Call it once, after the
     * last Google callout in the transaction, because DML before a callout makes the callout fail
     * with "You have uncommitted work pending". Does nothing if the token was not refreshed.
     * @param token The result returned by getValidAccessToken().
     */
    public static void persistRefreshedToken(TokenResult token) {
        if (token == null || !token.wasRefreshed) {
            return;
        }
        update as user new User(
            Id = UserInfo.getUserId(),
            Google_Access_Token__c = token.accessToken,
            Google_Token_Expiry__c = token.expiresAt
        );
    }
    
    /**
     * @description Checks if the current user has an active Google authentication session.
     * @return Boolean True if access token is present, false if missing or on error.
     */
    @AuraEnabled(cacheable=true)
    public static Boolean isUserAuthenticated() {
        List<User> users = [
            SELECT Google_Access_Token__c
            FROM User
            WHERE Id = :UserInfo.getUserId()
            WITH USER_MODE
            LIMIT 1
        ];
        return !users.isEmpty() && String.isNotBlank(users[0].Google_Access_Token__c);
    }

    /**
     * @description Retrieves the Google email address associated with the authenticated user.
     * @return String The Google email address, or null if missing/not authenticated.
     */
    @AuraEnabled(cacheable=true)
    public static String getAuthenticatedEmail() {
        try {
            User u = [
                SELECT Google_User_Email__c
                FROM User 
                WHERE Id = :UserInfo.getUserId() 
                LIMIT 1
            ];
            return u.Google_User_Email__c;
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * @description Decodes the JWT ID Token payload to extract the user's email.
     * @param idToken The raw encoded JWT token from Google.
     * @return String The user's email address found in the token payload.
     */
    private static String extractEmailFromIdToken(String idToken) {
        if (String.isBlank(idToken)) return null;

        List<String> parts = idToken.split('\\.');
        if (parts.size() < 2) return null;

        String payload = parts[1];
        payload = payload.replace('-', '+').replace('_', '/');

        Blob decoded = EncodingUtil.base64Decode(payload);
        String json = decoded.toString();

        Map<String, Object> data =
            (Map<String, Object>) System.JSON.deserializeUntyped(json);

        return (String) data.get('email');
    }
    
    /**
     * @description Clears Google authentication tokens and email from the User record.
     * Effectively logs the user out of the Google integration.
     * @throws AuraHandledException If the user record update fails.
     */
    @AuraEnabled
    public static void logoutUser() {
        try {
            update as user new User(
                Id = UserInfo.getUserId(),
                Google_Access_Token__c = null,
                Google_Refresh_Token__c = null,
                Google_User_Email__c = null,
                Google_Token_Expiry__c = null
            );
        } catch (Exception logoutException) {
            throw new AuraHandledException('Logout failed: ' + logoutException.getMessage());
        }
    }
}
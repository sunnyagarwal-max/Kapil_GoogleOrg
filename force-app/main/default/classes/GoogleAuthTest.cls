@IsTest
private class GoogleAuthTest {

    private static void setTokens(String accessToken, String refreshToken, Datetime expiry, String email){
        update new User(
            Id = UserInfo.getUserId(),
            Google_Access_Token__c  = accessToken,
            Google_Refresh_Token__c = refreshToken,
            Google_Token_Expiry__c  = expiry,
            Google_User_Email__c    = email
        );
    }

    private static User currentUser(){
        return [SELECT Google_Access_Token__c, Google_Refresh_Token__c, Google_Token_Expiry__c, Google_User_Email__c
                FROM User WHERE Id = :UserInfo.getUserId()];
    }

    @IsTest
    static void getAuthUrlRequestsOfflineAccess(){
        String url = GoogleAuth.getAuthUrl();

        System.assert(url.startsWith('https://accounts.google.com/o/oauth2/v2/auth?client_id='), url);
        System.assert(url.contains('&access_type=offline'), url);
        System.assert(url.contains(EncodingUtil.urlEncode(GoogleAuth.redirectUri(), 'UTF-8')), url);
        System.assert(GoogleAuth.redirectUri().endsWith('/apex/GoogleOAuthCallback'));
    }

    @IsTest
    static void requestAccessTokenSavesTokensAndEmail(){
        String idToken = 'header.' + EncodingUtil.base64Encode(Blob.valueOf('{"email":"person@example.com"}')) + '.signature';
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 200, GoogleHttpCalloutMock.tokenBody('new-access', 'new-refresh', idToken)));

        Test.startTest();
        Map<String, Object> result = GoogleAuth.requestAccessToken('auth-code');
        Test.stopTest();

        User u = currentUser();
        System.assertEquals(true, result.get('success'));
        System.assertEquals('new-access', u.Google_Access_Token__c);
        System.assertEquals('new-refresh', u.Google_Refresh_Token__c);
        System.assertEquals('person@example.com', u.Google_User_Email__c);
        System.assert(u.Google_Token_Expiry__c > System.now());
    }

    @IsTest
    static void requestAccessTokenThrowsOnGoogleError(){
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 400, '{"error":"invalid_grant"}'));

        Boolean thrown = false;
        Test.startTest();
        try {
            GoogleAuth.requestAccessToken('bad-code');
        } catch (AuraHandledException e) {
            thrown = true;
        }
        Test.stopTest();

        System.assert(thrown, 'A failed code exchange should throw');
    }

    @IsTest
    static void getValidAccessTokenReturnsUnexpiredToken(){
        setTokens('stored-access', 'stored-refresh', System.now().addHours(1), null);

        System.assertEquals('stored-access', GoogleAuth.getValidAccessToken());
    }

    @IsTest
    static void getValidAccessTokenRefreshesExpiredToken(){
        setTokens('old-access', 'stored-refresh', System.now().addHours(-1), null);
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 200, GoogleHttpCalloutMock.tokenBody('fresh-access', null, null)));

        Test.startTest();
        String token = GoogleAuth.getValidAccessToken();
        Test.stopTest();

        System.assertEquals('fresh-access', token);
        System.assertEquals('fresh-access', currentUser().Google_Access_Token__c);
    }

    @IsTest
    static void getValidAccessTokenThrowsWithoutRefreshToken(){
        setTokens(null, null, null, null);

        Boolean thrown = false;
        try {
            GoogleAuth.getValidAccessToken();
        } catch (AuraHandledException e) {
            thrown = true;
        }
        System.assert(thrown, 'Missing refresh token should throw');
    }

    @IsTest
    static void getValidAccessTokenThrowsWhenRefreshFails(){
        setTokens('old-access', 'stored-refresh', System.now().addHours(-1), null);
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 400, '{"error":"invalid_grant"}'));

        Boolean thrown = false;
        Test.startTest();
        try {
            GoogleAuth.getValidAccessToken();
        } catch (AuraHandledException e) {
            thrown = true;
        }
        Test.stopTest();

        System.assert(thrown, 'A failed refresh should throw');
    }

    @IsTest
    static void authStatusAndLogout(){
        setTokens('stored-access', 'stored-refresh', System.now().addHours(1), 'person@example.com');

        System.assertEquals(true, GoogleAuth.isUserAuthenticated());
        System.assertEquals('person@example.com', GoogleAuth.getAuthenticatedEmail());

        GoogleAuth.logoutUser();

        User u = currentUser();
        System.assertEquals(false, GoogleAuth.isUserAuthenticated());
        System.assertEquals(null, u.Google_Refresh_Token__c);
        System.assertEquals(null, u.Google_User_Email__c);
        System.assertEquals(null, u.Google_Token_Expiry__c);
    }
}

@IsTest
private class GoogleOAuthCallbackControllerTest {

    private static GoogleOAuthCallbackController openCallbackPage(String code){
        Test.setCurrentPage(Page.GoogleOAuthCallback);
        if(code != null){
            ApexPages.currentPage().getParameters().put('code', code);
        }
        return new GoogleOAuthCallbackController();
    }

    @IsTest
    static void connectsAccountWithCode(){
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 200, GoogleHttpCalloutMock.tokenBody('new-access', 'new-refresh', null)));
        GoogleOAuthCallbackController ctrl = openCallbackPage('auth-code');

        Test.startTest();
        PageReference result = ctrl.handleCallback();
        Test.stopTest();

        System.assertEquals(null, result);
        System.assertEquals('Google account connected successfully!', ctrl.message);
        System.assert(ctrl.targetUrl.endsWith('/lightning/n/Meeting_Selection_Configuration'), ctrl.targetUrl);
    }

    @IsTest
    static void reportsMissingCode(){
        GoogleOAuthCallbackController ctrl = openCallbackPage(null);

        ctrl.handleCallback();

        System.assertEquals('Authorization code missing.', ctrl.message);
    }

    @IsTest
    static void reportsTokenExchangeError(){
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 400, '{"error":"invalid_grant"}'));
        GoogleOAuthCallbackController ctrl = openCallbackPage('bad-code');

        Test.startTest();
        ctrl.handleCallback();
        Test.stopTest();

        System.assert(ctrl.message.startsWith('Error:'), ctrl.message);
        System.assertEquals('/', ctrl.targetUrl);
    }
}

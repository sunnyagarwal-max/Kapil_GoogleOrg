/**
 * @description Controller class for the Google OAuth2 callback Visualforce page.
 * Processes the authorization code returned by Google, triggers the token exchange,
 * and determines the post-authentication navigation path.
 */
public with sharing class GoogleOAuthCallbackController {

    /** @description The status or error message to display on the callback page. */
    public String message { get; set; }
    /** @description The destination URL the user will be redirected to after processing. */
    public String targetUrl { get; set; }

    /**
     * @description Core logic for handling the OAuth callback. Extracts the 'code' parameter
     * from the URL, calls GoogleAuth to exchange it for tokens, and constructs 
     * the Lightning redirect URL.
     * @return PageReference Always returns null as redirection is typically handled via 
     * client-side JavaScript in the Visualforce page using the targetUrl property.
     */
    public PageReference handleCallback() {

        try {
            String code = ApexPages.currentPage().getParameters().get('code');
            //Fetch Org Domain Automatically
            String baseDomain = System.Url.getOrgDomainUrl().toExternalForm();
            
            // Construct the path to your Lightning App Page
            this.targetUrl = baseDomain + '/lightning/n/Meeting_Selection_Configuration';

            if (String.isBlank(code)) {
                message = 'Authorization code missing.';
                return null;
            }

            // Exchange code for token
            GoogleAuth.requestAccessToken(code);

            message = 'Google account connected successfully!';

        } catch (Exception e) {
            message = 'Error: ' + e.getMessage();
            this.targetUrl = '/'; // Fallback to home on error
        }
        return null;
    }
}
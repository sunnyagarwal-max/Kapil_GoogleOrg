/**
 * @description Shared HttpCalloutMock for the Google integration tests.
 * Responds to a request with the first route whose endpoint fragment is contained in
 * the request endpoint; unmatched requests get a 404.
 */
@IsTest
public class GoogleHttpCalloutMock implements HttpCalloutMock {

    public static final String TOKEN_ENDPOINT    = 'oauth2.googleapis.com/token';
    public static final String CALENDAR_ENDPOINT = 'calendar/v3/calendars/primary/events';
    public static final String DRIVE_LIST        = 'drive/v3/files?q=';
    public static final String DRIVE_EXPORT      = '/export?mimeType=text/plain';

    private class Route {
        String endpointPart;
        Integer statusCode;
        String body;
    }

    private List<Route> routes = new List<Route>();
    public List<String> requestedEndpoints = new List<String>();

    public GoogleHttpCalloutMock addRoute(String endpointPart, Integer statusCode, String body){
        Route r = new Route();
        r.endpointPart = endpointPart;
        r.statusCode = statusCode;
        r.body = body;
        routes.add(r);
        return this;
    }

    public HttpResponse respond(HttpRequest req){
        requestedEndpoints.add(req.getEndpoint());

        HttpResponse res = new HttpResponse();
        res.setHeader('Content-Type', 'application/json');
        for(Route r : routes){
            if(req.getEndpoint().contains(r.endpointPart)){
                res.setStatusCode(r.statusCode);
                res.setStatus(r.statusCode == 200 ? 'OK' : 'Error');
                res.setBody(r.body);
                return res;
            }
        }
        res.setStatusCode(404);
        res.setStatus('Not Found');
        res.setBody('{"error":"No mock route for this endpoint"}');
        return res;
    }

    /**
    * tokenBody()
    * Builds a Google token endpoint response.
    */
    public static String tokenBody(String accessToken, String refreshToken, String idToken){
        Map<String, Object> body = new Map<String, Object>{
            'access_token' => accessToken,
            'expires_in'   => 3599,
            'token_type'   => 'Bearer'
        };
        if(refreshToken != null){
            body.put('refresh_token', refreshToken);
        }
        if(idToken != null){
            body.put('id_token', idToken);
        }
        return JSON.serialize(body);
    }
}

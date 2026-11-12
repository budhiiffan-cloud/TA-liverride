// Public anon project JWT, not a user token or a service-role credential.
// Used only for the pre-login function; its gateway keeps verify_jwt=true.
class EmailAuthConfig {
  static const publicProjectJwt =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJyZ2N2aWt3dXFzeHJ6ZW5nZG91Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTAwNTUxNzMsImV4cCI6MjEwNTYzMTE3M30.PxmYrp0i9XjhZU9blYlDMn4ZsHZBKQrn3ehh6HXpjCo';
}

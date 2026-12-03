class HostValidationMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        # ALB health probes use the task's private IP as Host. Exempt only this
        # exact readiness URL; it never builds URLs or reflects the Host header.
        if request.path != "/health":
            request.get_host()
        return self.get_response(request)

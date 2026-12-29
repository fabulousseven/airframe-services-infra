region             = "eu-west-2"
app_repository     = "fabulousseven/airframe-services"
certificate_domain = "*.tracktribe.co.uk"
admin_host         = "admin.tracktribe.co.uk"
services_host      = "services.tracktribe.co.uk"
media_host         = "media.tracktribe.co.uk"

# Who can open the admin consoles. Use fixed addresses you control (home or office broadband), as /32.
# Through Zscaler the load balancer sees Zscaler's shared egress address (147.161.x.x on 2026-12-28), not yours:
# allowing that lets anyone on the same Zscaler node reach the console's sign-in page, and it changes.
admin_allowed_cidrs = [
  # "203.0.113.10/32", # home
]

task_cpu    = 1024
task_memory = 2048

app_environment = {
  # CALENDAR_SYNC = "off" # one task, so the in-process calendar sync can stay on in Phase 1
}

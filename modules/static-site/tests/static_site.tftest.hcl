# Unit tests with a mocked AWS provider: no credentials, no network calls to
# AWS, no cost. They pin the behaviour the cutover depends on.

mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn                         = "arn:aws:s3:::example-site"
      bucket_regional_domain_name = "example-site.s3.eu-central-1.amazonaws.com"
    }
  }

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn            = "arn:aws:cloudfront::123456789012:distribution/EDFDVBD6EXAMPLE"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [
        { domain_name = "example.org", resource_record_name = "_a.example.org.", resource_record_type = "CNAME", resource_record_value = "_a.acm-validations.aws." },
        { domain_name = "www.example.org", resource_record_name = "_b.www.example.org.", resource_record_type = "CNAME", resource_record_value = "_b.acm-validations.aws." },
        { domain_name = "next.example.org", resource_record_name = "_c.next.example.org.", resource_record_type = "CNAME", resource_record_value = "_c.acm-validations.aws." },
      ]
    }
  }

  mock_resource "aws_cloudfront_function" {
    defaults = {
      arn = "arn:aws:cloudfront::123456789012:function/example-org-viewer-request"
    }
  }

  mock_resource "aws_cloudwatch_log_delivery_source" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:delivery-source:example-org-access-logs"
    }
  }

  mock_resource "aws_cloudwatch_log_delivery_destination" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:delivery-destination:example-org-access-logs"
    }
  }
}

variables {
  canonical_host = "example.org"
  www_host       = "www.example.org"
  test_host      = "next.example.org"
  zone_id        = "Z0000000000000000000"
  bucket_name    = "example-site"
  log_bucket_arn = "arn:aws:s3:::example-logs"
}

run "stage_0_serves_the_test_host_only" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["next.example.org"])
    error_message = "Before stage 1 only the test host is attached."
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var REDIRECT_HOSTS = [];")
    error_message = "Before stage 1 no host redirects."
  }

  assert {
    condition     = aws_route53_record.canonical["A"].records == toset(var.github_pages.ipv4) && aws_route53_record.canonical["AAAA"].records == toset(var.github_pages.ipv6)
    error_message = "The apex records keep the GitHub Pages values."
  }

  assert {
    condition     = aws_route53_record.www[0].records == toset(["example.org"])
    error_message = "www is a CNAME to the apex, never into github.io (CAA)."
  }

  assert {
    condition     = aws_acm_certificate.this.subject_alternative_names == toset(["www.example.org", "next.example.org"])
    error_message = "The certificate covers every host from the start."
  }

  assert {
    condition     = length(aws_route53_record.certificate_validation) == 3
    error_message = "One validation record per certificate host."
  }
}

run "bucket_is_private" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.site.block_public_acls,
      aws_s3_bucket_public_access_block.site.block_public_policy,
      aws_s3_bucket_public_access_block.site.ignore_public_acls,
      aws_s3_bucket_public_access_block.site.restrict_public_buckets,
    ])
    error_message = "All four public access blocks are on."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.site.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs are disabled."
  }
}

run "only_the_distribution_reads_the_bucket" {
  command = apply

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.site.policy).Statement :
      s.Effect == "Allow" && s.Principal == { Service = "cloudfront.amazonaws.com" } && s.Action == "s3:GetObject" && s.Condition.StringEquals["AWS:SourceArn"] == "arn:aws:cloudfront::123456789012:distribution/EDFDVBD6EXAMPLE"
    ])
    error_message = "The bucket policy allows reads by this distribution through OAC."
  }

  assert {
    condition = length([
      for s in jsondecode(aws_s3_bucket_policy.site.policy).Statement : s if s.Effect == "Allow"
    ]) == 1
    error_message = "The bucket policy allows nothing else."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.site.policy).Statement :
      s.Effect == "Deny" && s.Condition.Bool["aws:SecureTransport"] == "false"
    ])
    error_message = "Plain HTTP requests to the bucket are denied."
  }
}

run "stage_1_attaches_the_canonical_hosts_without_dns_change" {
  command = plan

  variables {
    attach_canonical_hosts = true
  }

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["example.org", "www.example.org", "next.example.org"])
    error_message = "Stage 1 attaches the apex and www hosts."
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var REDIRECT_HOSTS = [\"www.example.org\"];")
    error_message = "Stage 1 redirects www to the apex."
  }

  assert {
    condition     = aws_route53_record.canonical["A"].records == toset(var.github_pages.ipv4) && length(aws_route53_record.canonical["A"].alias) == 0
    error_message = "Stage 1 leaves DNS on GitHub Pages."
  }
}

run "stage_2_points_dns_at_cloudfront" {
  command = apply

  variables {
    attach_canonical_hosts = true
    dns_target             = "cloudfront"
  }

  assert {
    condition     = one(aws_route53_record.canonical["A"].alias).name == "d111111abcdef8.cloudfront.net" && one(aws_route53_record.canonical["AAAA"].alias).name == "d111111abcdef8.cloudfront.net"
    error_message = "Stage 2 aliases the apex A and AAAA records to the distribution."
  }

  assert {
    condition     = aws_route53_record.canonical["A"].records == null
    error_message = "Stage 2 drops the GitHub Pages addresses."
  }

  assert {
    condition     = aws_route53_record.www[0].records == toset(["example.org"])
    error_message = "In stage 2 www still follows the apex."
  }
}

run "dns_switch_needs_stage_1" {
  command = plan

  variables {
    dns_target = "cloudfront"
  }

  expect_failures = [var.dns_target]
}

run "logs_never_record_ip_addresses" {
  command = plan

  assert {
    condition     = length(setintersection(toset(aws_cloudwatch_log_delivery.this.record_fields), toset(["c-ip", "x-forwarded-for", "c-port", "cs(Cookie)", "cs-uri-query"]))) == 0
    error_message = "The default log fields carry no IP address, port, cookie or query string."
  }

  assert {
    condition     = aws_cloudwatch_log_delivery_destination.this.delivery_destination_configuration[0].destination_resource_arn == "arn:aws:s3:::example-logs/cloudfront/example.org"
    error_message = "Each site writes under its own prefix."
  }
}

run "ip_fields_are_refused" {
  command = plan

  variables {
    log_record_fields = ["date", "time", "c-ip"]
  }

  expect_failures = [var.log_record_fields]
}

run "security_headers" {
  command = plan

  assert {
    condition     = aws_cloudfront_response_headers_policy.this.security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 31536000
    error_message = "HSTS for one year."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021"
    error_message = "TLS 1.2 or later only."
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.default_cache_behavior).viewer_protocol_policy == "redirect-to-https"
    error_message = "Plain HTTP redirects to HTTPS."
  }
}

run "path_redirects_default_to_none" {
  command = plan

  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var PATH_REDIRECTS = {};")
    error_message = "With no path_redirects the function carries an empty table."
  }
}

run "path_redirects_render_into_the_function" {
  command = plan

  variables {
    path_redirects = {
      "/old/" = "/new/"
    }
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var PATH_REDIRECTS = {\"/old/\":\"/new/\"};")
    error_message = "path_redirects render as a JSON table in the function."
  }
}

run "path_redirects_reject_unanchored_keys" {
  command = plan

  variables {
    path_redirects = {
      "old" = "/new/"
    }
  }

  expect_failures = [var.path_redirects]
}

run "path_redirects_reject_loops" {
  command = plan

  variables {
    path_redirects = {
      "/old/" = "/old/new/"
    }
  }

  expect_failures = [var.path_redirects]
}

run "cache_rules_default_to_none" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 0
    error_message = "Without cache_rules only the default behaviour exists, as before."
  }

  assert {
    condition     = length(aws_cloudfront_response_headers_policy.rule) == 0
    error_message = "Without cache_rules no extra response headers policy exists."
  }
}

run "cache_rules_become_ordered_behaviours_with_their_cache_control" {
  command = plan

  variables {
    cache_rules = [
      { name = "latest", path_pattern = "/data/latest.json", cache_policy_id = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad", cache_control = "no-cache" },
      { name = "builds", path_pattern = "/data/????-??-??/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6", cache_control = "public, max-age=31536000, immutable" },
      { name = "plain", path_pattern = "/static/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" },
    ]
  }

  assert {
    condition     = [for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern] == ["/data/latest.json", "/data/????-??-??/*", "/static/*"]
    error_message = "Behaviours keep the list order: the most specific pattern first."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
    error_message = "latest.json uses the managed CachingDisabled policy."
  }

  assert {
    condition = alltrue([
      for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.viewer_protocol_policy == "redirect-to-https" && toset(b.allowed_methods) == toset(["GET", "HEAD", "OPTIONS"])
    ])
    error_message = "Every behaviour redirects to HTTPS and allows reads only."
  }

  assert {
    condition     = [for i in aws_cloudfront_response_headers_policy.rule["builds"].custom_headers_config[0].items : i.value if i.header == "Cache-Control"] == ["public, max-age=31536000, immutable"]
    error_message = "Dated builds are cached for a year, immutable."
  }

  assert {
    condition     = length(aws_cloudfront_response_headers_policy.rule) == 2
    error_message = "A rule without cache_control shares the default response headers policy."
  }

  assert {
    condition     = aws_cloudfront_response_headers_policy.rule["latest"].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 31536000
    error_message = "A rule's policy keeps the security headers."
  }
}

run "cache_rules_reject_a_duplicate_name" {
  command = plan

  variables {
    cache_rules = [
      { name = "a", path_pattern = "/a/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" },
      { name = "a", path_pattern = "/b/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" },
    ]
  }

  expect_failures = [var.cache_rules]
}

run "cache_rules_reject_a_pattern_without_a_leading_slash" {
  command = plan

  variables {
    cache_rules = [
      { name = "a", path_pattern = "data/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6" },
    ]
  }

  expect_failures = [var.cache_rules]
}

run "markdown_twin_canonical_is_off_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_function.twin_canonical) == 0 && length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 0
    error_message = "Without the switch there is no twin function and no twin behaviour."
  }
}

run "markdown_twins_get_their_own_behaviour" {
  command = apply

  variables {
    markdown_twin_canonical = true
    cache_rules = [
      { name = "plain", path_pattern = "/static/*", cache_policy_id = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" },
    ]
  }

  assert {
    condition     = [for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern] == ["/static/*", "*index.html.md"]
    error_message = "The twin behaviour comes after the cache rules, and its pattern has no slash, or CloudFront leaves out the home page's twin."
  }

  assert {
    condition     = toset([for f in aws_cloudfront_distribution.this.ordered_cache_behavior[1].function_association : f.event_type]) == toset(["viewer-request", "viewer-response"])
    error_message = "Twins keep the viewer-request function (redirects of old addresses) and add the viewer-response one."
  }

  assert {
    condition = alltrue([
      for b in concat([aws_cloudfront_distribution.this.ordered_cache_behavior[0]], aws_cloudfront_distribution.this.default_cache_behavior) :
      [for f in b.function_association : f.event_type] == ["viewer-request"]
    ])
    error_message = "No other behaviour runs the viewer-response function."
  }

  assert {
    condition = alltrue([
      for k in ["target_origin_id", "viewer_protocol_policy", "allowed_methods", "cached_methods", "compress", "cache_policy_id", "response_headers_policy_id"] :
      aws_cloudfront_distribution.this.ordered_cache_behavior[1][k] == one(aws_cloudfront_distribution.this.default_cache_behavior)[k]
    ])
    error_message = "In everything else a twin is served like the default behaviour: same cache policy, same headers."
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.twin_canonical[0].code, "var CANONICAL_HOST = \"example.org\";")
    error_message = "The canonical host is rendered into the function."
  }
}

# A new domain whose registration is not finished: the first apply must still succeed.
run "domain_not_ready_serves_from_cloudfront_and_waits_for_nothing" {
  command = plan

  variables {
    attach_canonical_hosts = true
    dns_target             = "cloudfront"
    custom_domain_ready    = false
  }

  assert {
    condition     = length(aws_acm_certificate_validation.this) == 0
    error_message = "Nothing waits for certificate validation while the domain is not ready."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.aliases) == 0
    error_message = "No host is attached before the domain is ready."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate == true
    error_message = "The distribution uses the CloudFront certificate until then."
  }

  assert {
    condition     = length(aws_route53_record.canonical) == 0 && length(aws_route53_record.www) == 0 && length(aws_route53_record.test) == 0
    error_message = "No DNS record points at the distribution before the domain is ready."
  }

  assert {
    condition     = length(aws_route53_record.certificate_validation) == 3 && aws_acm_certificate.this.domain_name == "example.org"
    error_message = "The certificate is requested and its validation records are written, so ACM can validate as soon as the delegation is live."
  }
}

run "domain_ready_attaches_the_validated_certificate_and_the_hosts" {
  command = apply

  variables {
    attach_canonical_hosts = true
    dns_target             = "cloudfront"
    custom_domain_ready    = true
  }

  assert {
    condition     = length(aws_acm_certificate_validation.this) == 1
    error_message = "The certificate validation is awaited once the domain is ready."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["example.org", "www.example.org", "next.example.org"])
    error_message = "Every host is attached."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.viewer_certificate[0].ssl_support_method == "sni-only" && aws_cloudfront_distribution.this.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021"
    error_message = "The ACM certificate is served over SNI with TLS 1.2 or later."
  }
}

run "cors_headers_stay_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_response_headers_policy.this.cors_config) == 1
    error_message = "Sites that moved from GitHub Pages keep the CORS headers unless they opt out."
  }
}

run "a_one_origin_site_can_drop_cors_and_with_it_vary_origin" {
  command = plan

  variables {
    cors_allow_all = false
    cache_rules = [
      { name = "builds", path_pattern = "/data/????-??-??/*", cache_policy_id = "658327ea-f89d-4fab-a63d-7e88639e58f6", cache_control = "public, max-age=31536000, immutable" },
    ]
  }

  assert {
    condition     = length(aws_cloudfront_response_headers_policy.this.cors_config) == 0
    error_message = "The default headers policy has no CORS config."
  }

  assert {
    condition     = alltrue([for p in aws_cloudfront_response_headers_policy.rule : length(p.cors_config) == 0])
    error_message = "A cache rule's headers policy has no CORS config either."
  }
}

run "geolocation_is_off_unless_a_site_turns_it_on" {
  command = plan

  assert {
    condition     = strcontains(one(aws_cloudfront_response_headers_policy.this.custom_headers_config[0].items).value, "geolocation=()")
    error_message = "The default Permissions-Policy turns geolocation off."
  }
}

#!/usr/bin/env ruby
# frozen_string_literal: true

require 'yaml'

CONFIG_PATH = ARGV[0] || 'gitops/config/homelab-config.yaml'

DEFAULTS = {
  'git' => {
    'repoURL' => 'https://github.com/your-user/Home-Lab-GitOps.git',
    'targetRevision' => 'main'
  },
  'cluster' => {
    'contactEmail' => 'admin@example.com'
  },
  'certManager' => {
    'issuerName' => 'letsencrypt'
  },
  'domain' => {
    'hosts' => {
      'argocd' => 'argo.example.com',
      'dashboard' => 'dashboard.example.com',
      'keycloak' => 'key.example.com',
      'logging' => 'logging.example.com',
      'alertmanager' => 'alertmanager.example.com',
      'grafana' => 'grafana.example.com',
      'longhorn' => 'storage.example.com',
      'upsnap' => 'upsnap.example.com',
      'wordpress' => 'example.com'
    },
    'tlsSecrets' => {
      'argocd' => 'argocd-tls',
      'dashboard' => 'kubernetes-dashboard-tls',
      'keycloak' => 'keycloak-tls',
      'logging' => 'logging-tls',
      'alertmanager' => 'alertmanager-example.com-tls',
      'grafana' => 'grafana-example.com-tls',
      'longhorn' => 'keycloak-tls',
      'upsnap' => 'upsnap-tls',
      'oauth2Proxy' => 'dashboard-auth-tls'
    }
  },
  'oauth2Proxy' => {
    'oidcRealmPath' => '/realms/kubernetes',
    'existingSecret' => 'oauth2-proxy-secret'
  },
  'wordpress' => {
    'adminEmail' => 'admin@example.com',
    'smtpUser' => 'REPLACE_ME',
    'existingAdminSecret' => 'wp-admin',
    'existingSmtpSecret' => 'wp-smtp',
    'existingDbSecret' => 'wordpress-db-auth'
  },
  'storage' => {
    'className' => 'longhorn'
  },
  'helm' => {
    'chartVersions' => {
      'dashboard' => '*',
      'oauth2Proxy' => '*',
      'prometheus' => '*',
      'wordpress' => '*',
      'fluentBit' => '*',
      'longhorn' => '1.10.1'
    }
  },
  'credentials' => {
    'fluentbit' => {
      'esPassword' => 'REPLACE_ME'
    },
    'apmAgent' => {
      'elasticPassword' => 'REPLACE_ME',
      'sourceMappingApiKey' => 'REPLACE_ME',
      'agentConfigApiKey' => 'REPLACE_ME',
      'uninstallTokenHash' => 'REPLACE_ME',
      'signingKey' => 'REPLACE_ME'
    }
  }
}.freeze

unless File.exist?(CONFIG_PATH)
  warn "Config not found: #{CONFIG_PATH}"
  warn 'Copy gitops/config/homelab-config.example.yaml to gitops/config/homelab-config.yaml and edit only what you need.'
  exit 1
end

config = YAML.safe_load(File.read(CONFIG_PATH)) || {}

def cfg(config, path, default)
  value = path.reduce(config) { |acc, key| acc.is_a?(Hash) ? acc[key] : nil }
  value.nil? ? default : value
end

def read_yaml(path)
  YAML.safe_load(File.read(path))
end

def write_yaml(path, obj)
  File.write(path, obj.to_yaml(line_width: -1))
end

def each_hash(node, &block)
  case node
  when Hash
    yield node
    node.each_value { |v| each_hash(v, &block) }
  when Array
    node.each { |v| each_hash(v, &block) }
  end
end

def update_github_sources!(obj, repo_url, target_revision)
  each_hash(obj) do |h|
    next unless h['repoURL'].is_a?(String)
    next unless h['repoURL'].include?('github.com') || h['repoURL'].include?('<your-user>')

    h['repoURL'] = repo_url
    h['targetRevision'] = target_revision if h.key?('targetRevision') || h.key?('path') || h.key?('ref')
  end
end

def update_ingress(path, host, tls_secret)
  doc = read_yaml(path)
  doc['spec'] ||= {}

  rules = doc['spec']['rules'] || []
  rules.each { |r| r['host'] = host }
  doc['spec']['rules'] = rules

  tls = doc['spec']['tls'] || []
  tls.each do |t|
    t['hosts'] = [host]
    t['secretName'] = tls_secret if tls_secret
  end
  doc['spec']['tls'] = tls

  write_yaml(path, doc)
end

def set_cluster_issuer_annotation!(obj, issuer_name)
  each_hash(obj) do |h|
    next unless h.key?('cert-manager.io/cluster-issuer')

    h['cert-manager.io/cluster-issuer'] = issuer_name
  end
end

def update_chart_version(path, version)
  doc = read_yaml(path)
  sources = doc.dig('spec', 'sources')
  return unless sources.is_a?(Array)

  chart_source = sources.find { |s| s.is_a?(Hash) && s['chart'] }
  return unless chart_source

  chart_source['targetRevision'] = version
  write_yaml(path, doc)
end

root_repo = cfg(config, ['git', 'repoURL'], DEFAULTS['git']['repoURL'])
root_rev = cfg(config, ['git', 'targetRevision'], DEFAULTS['git']['targetRevision'])
contact_email = cfg(config, ['cluster', 'contactEmail'], DEFAULTS['cluster']['contactEmail'])
issuer_name = cfg(config, ['certManager', 'issuerName'], DEFAULTS['certManager']['issuerName'])
storage_class = cfg(config, ['storage', 'className'], DEFAULTS['storage']['className'])

hosts = DEFAULTS['domain']['hosts'].merge(cfg(config, ['domain', 'hosts'], {}) || {})
tls = DEFAULTS['domain']['tlsSecrets'].merge(cfg(config, ['domain', 'tlsSecrets'], {}) || {})

chart_versions = DEFAULTS['helm']['chartVersions'].merge(cfg(config, ['helm', 'chartVersions'], {}) || {})

# 1) ArgoCD bootstrap/apps repo sources
Dir['gitops/bootstrap/*.yaml'].each do |path|
  doc = read_yaml(path)
  update_github_sources!(doc, root_repo, root_rev)
  write_yaml(path, doc)
end

Dir['gitops/apps/*.yaml'].each do |path|
  doc = read_yaml(path)
  update_github_sources!(doc, root_repo, root_rev)
  write_yaml(path, doc)
end

# 2) ArgoCD chart versions
update_chart_version('gitops/apps/dashboard.yaml', chart_versions['dashboard'])
update_chart_version('gitops/apps/oauth2-proxy.yaml', chart_versions['oauth2Proxy'])
update_chart_version('gitops/apps/prometheus.yaml', chart_versions['prometheus'])
update_chart_version('gitops/apps/wordpress.yaml', chart_versions['wordpress'])
update_chart_version('gitops/apps/fluent-bit.yaml', chart_versions['fluentBit'])
update_chart_version('gitops/apps/longhorn.yaml', chart_versions['longhorn'])

# 3) Ingress hosts/tls
update_ingress('gitops/manifests/argocd/ingress.yaml', hosts['argocd'], tls['argocd'])
update_ingress('gitops/manifests/dashboard/ingress.yaml', hosts['dashboard'], tls['dashboard'])
update_ingress('gitops/manifests/keycloak/ingress.yaml', hosts['keycloak'], tls['keycloak'])
update_ingress('gitops/manifests/logging/kibana-ingress.yaml', hosts['logging'], tls['logging'])
update_ingress('gitops/manifests/logging/alertmanager-ingress.yaml', hosts['alertmanager'], tls['alertmanager'])
update_ingress('gitops/manifests/longhorn/ingress.yaml', hosts['longhorn'], tls['longhorn'])
update_ingress('gitops/manifests/upsnap/ingress.yaml', hosts['upsnap'], tls['upsnap'])

# 4) Cert-manager issuer/email
issuer_path = 'gitops/manifests/cert-manager/cluster-issuer.yaml'
issuer = read_yaml(issuer_path)
issuer['metadata']['name'] = issuer_name
issuer['spec']['acme']['email'] = contact_email
write_yaml(issuer_path, issuer)

issuer_annotation_files = [
  'gitops/manifests/argocd/ingress.yaml',
  'gitops/manifests/dashboard/ingress.yaml',
  'gitops/manifests/keycloak/ingress.yaml',
  'gitops/manifests/logging/kibana-ingress.yaml',
  'gitops/manifests/logging/alertmanager-ingress.yaml',
  'gitops/manifests/longhorn/ingress.yaml',
  'gitops/manifests/upsnap/ingress.yaml',
  'gitops/values/oauth2-proxy/values.yaml',
  'gitops/values/prometheus/values.yaml',
  'gitops/values/wordpress/values.yaml'
]
issuer_annotation_files.each do |path|
  doc = read_yaml(path)
  set_cluster_issuer_annotation!(doc, issuer_name)
  write_yaml(path, doc)
end

# 5) Helm values: oauth2-proxy
oauth_path = 'gitops/values/oauth2-proxy/values.yaml'
oauth = read_yaml(oauth_path)
realm_path = cfg(config, ['oauth2Proxy', 'oidcRealmPath'], DEFAULTS['oauth2Proxy']['oidcRealmPath'])
keycloak_url = "https://#{hosts['keycloak']}#{realm_path}"

oauth_existing_secret = cfg(config, ['oauth2Proxy', 'existingSecret'], DEFAULTS['oauth2Proxy']['existingSecret'])
oauth['config']['existingSecret'] = oauth_existing_secret
oauth['extraArgs']['oidc-issuer-url'] = keycloak_url
oauth['extraArgs']['redirect-url'] = "https://#{hosts['dashboard']}/oauth2/callback"
oauth['extraArgs']['extra-jwt-issuers'] = "#{keycloak_url}=kubernetes-dashboard"
oauth['ingress']['hosts'] = [hosts['dashboard']]
oauth['ingress']['tls'] = [{ 'secretName' => tls['oauth2Proxy'], 'hosts' => [hosts['dashboard']] }]
write_yaml(oauth_path, oauth)

# 6) Helm values: prometheus/grafana
prom_path = 'gitops/values/prometheus/values.yaml'
prom = read_yaml(prom_path)
prom['prometheus']['prometheusSpec']['storageSpec']['volumeClaimTemplate']['spec']['storageClassName'] = storage_class
prom['alertmanager']['alertmanagerSpec']['storage']['volumeClaimTemplate']['spec']['storageClassName'] = storage_class
prom['grafana']['persistence']['storageClassName'] = storage_class
prom['grafana']['ingress']['hosts'] = [hosts['grafana']]
prom['grafana']['ingress']['tls'] = [{ 'hosts' => [hosts['grafana']], 'secretName' => tls['grafana'] }]
write_yaml(prom_path, prom)

# 7) Helm values: wordpress
wp_path = 'gitops/values/wordpress/values.yaml'
wp = read_yaml(wp_path)
wp['global']['storageClass'] = storage_class
wp['persistence']['storageClass'] = storage_class
wp['mariadb']['primary']['persistence']['storageClass'] = storage_class
wp['ingress']['hostname'] = hosts['wordpress']
wp['wordpressEmail'] = cfg(config, ['wordpress', 'adminEmail'], DEFAULTS['wordpress']['adminEmail']) || contact_email
wp['smtpUser'] = cfg(config, ['wordpress', 'smtpUser'], DEFAULTS['wordpress']['smtpUser'])
wp['existingSecret'] = cfg(config, ['wordpress', 'existingAdminSecret'], DEFAULTS['wordpress']['existingAdminSecret'])
wp['existingSmtpSecret'] = cfg(config, ['wordpress', 'existingSmtpSecret'], DEFAULTS['wordpress']['existingSmtpSecret'])
wp['mariadb']['auth']['existingSecret'] = cfg(config, ['wordpress', 'existingDbSecret'], DEFAULTS['wordpress']['existingDbSecret'])
write_yaml(wp_path, wp)

# 8) Helm values: fluent-bit
fluent_path = 'gitops/values/fluentbit/values.yaml'
fluent = read_yaml(fluent_path)
fluent_password = cfg(config, ['credentials', 'fluentbit', 'esPassword'], DEFAULTS['credentials']['fluentbit']['esPassword'])
fluent_outputs = fluent.dig('config', 'outputs')
if fluent_outputs.is_a?(String)
  fluent['config']['outputs'] = fluent_outputs.gsub(/HTTP_Passwd\s+\S+/, "HTTP_Passwd     #{fluent_password}")
end
write_yaml(fluent_path, fluent)

# 9) Logging manifest: apm-agent embedded policy values
apm_path = 'gitops/manifests/logging/apm-agent.yaml'
apm_lines = File.readlines(apm_path)
apm_password = cfg(config, ['credentials', 'apmAgent', 'elasticPassword'], DEFAULTS['credentials']['apmAgent']['elasticPassword'])
source_mapping_api_key = cfg(config, ['credentials', 'apmAgent', 'sourceMappingApiKey'], DEFAULTS['credentials']['apmAgent']['sourceMappingApiKey'])
agent_config_api_key = cfg(config, ['credentials', 'apmAgent', 'agentConfigApiKey'], DEFAULTS['credentials']['apmAgent']['agentConfigApiKey'])
uninstall_token_hash = cfg(config, ['credentials', 'apmAgent', 'uninstallTokenHash'], DEFAULTS['credentials']['apmAgent']['uninstallTokenHash'])
signing_key = cfg(config, ['credentials', 'apmAgent', 'signingKey'], DEFAULTS['credentials']['apmAgent']['signingKey'])

password_replaced = false
api_key_count = 0
apm_lines.map! do |line|
  if !password_replaced && line =~ /^(\s*)password:\s*'[^']*'\s*$/
    password_replaced = true
    "#{$1}password: '#{apm_password}'\n"
  elsif line =~ /^(\s*)api_key:\s*'[^']*'\s*$/
    api_key_count += 1
    value = api_key_count == 1 ? source_mapping_api_key : agent_config_api_key
    "#{$1}api_key: '#{value}'\n"
  elsif line =~ /^(\s*)uninstall_token_hash:\s*\S+\s*$/
    "#{$1}uninstall_token_hash: #{uninstall_token_hash}\n"
  elsif line =~ /^(\s*)signing_key:\s*\S+\s*$/
    "#{$1}signing_key: #{signing_key}\n"
  else
    line
  end
end
File.write(apm_path, apm_lines.join)

puts "Applied unified config from #{CONFIG_PATH}"

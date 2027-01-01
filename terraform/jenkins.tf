# DNS entry for jenkins
resource "google_compute_global_address" "jenkins_static_ip" {
  name = "${var.project_name}-jenkins-ip"
}

resource "google_dns_record_set" "jenkins-recordset" {
  managed_zone = google_dns_managed_zone.parent-zone.name
  name         = "jenkins.${var.dns_name}."
  type         = "A"
  rrdatas      = [google_compute_global_address.jenkins_static_ip.address]
  ttl          = 1800
}

resource "kubernetes_namespace_v1" "jenkins-worker" {
  metadata {
    name = "jenkins-worker"
    annotations = {
      "cnrm.cloud.google.com/project-id" = var.project_id
    }
  }
}
resource "kubernetes_namespace_v1" "jenkins-namespace" {
  metadata {
    name = "jenkins-controller"
  }
}

# Give default service account access to secrets for Jenkins Kubernetes Credentials Provider plugin
resource "kubernetes_role_v1" "jenkins-secrets-role" {
  metadata {
    name      = "jenkins-secrets"
  }

  rule {
    api_groups = [""]
    resources  = ["secrets"]
    verbs = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding_v1" "jenkins-secrets-role-binding" {
  metadata {
    name      = "jenkins-secrets"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = "jenkins-secrets"
  }
  subject {
    kind      = "ServiceAccount"
    name      = "jenkins"
    namespace = "default"
  }
}

# Jenkins k8s plugin GCloud service account
resource "google_service_account" "jenkins" {
  account_id   = "${var.project_name}-jenkins"
  display_name = "${var.project_name} Jenkins service account"
}

resource "google_project_iam_member" "jenkins_compute_role" {
  project = var.project_id
  role    = "roles/compute.instanceAdmin.v1"
  member  = "serviceAccount:${google_service_account.jenkins.email}"
}

resource "google_project_iam_member" "jenkins_list_pods_role" {
  project = var.project_id
  role    = "roles/container.developer"
  member  = "serviceAccount:${google_service_account.jenkins.email}"
}

resource "google_project_iam_member" "jenkins_storage_buckets_role" {
  project = var.project_id
  role    = "roles/storage.admin"
  member  = "serviceAccount:${google_service_account.jenkins.email}"
}

resource "google_project_iam_member" "jenkins_sql_addmin_role" {
  project = var.project_id
  role    = "roles/cloudsql.admin"
  member  = "serviceAccount:${google_service_account.jenkins.email}"
}

resource "google_project_iam_member" "jenkins_artifact_registry_writer_role" {
  project = var.project_id
  role    = "roles/artifactregistry.writer"
  member  = "serviceAccount:${google_service_account.jenkins.email}"
}

resource "google_service_account_key" "jenkins" {
  service_account_id = google_service_account.jenkins.name
}

resource "kubernetes_secret_v1" "jenkins-gke-sa" {
  metadata {
    name = "jenkins-gke-sa"
    labels = {
      "jenkins.io/credentials-type" = "secretFile"
    }
    annotations = {
      "kubernetes.io/credentials-description" = "Credentials for GKE service account"
    }
  }
  data = {
    filename = "gke-sa-key.json"
  }
  binary_data = {
    data = google_service_account_key.jenkins.private_key
  }
}

resource "google_compute_managed_ssl_certificate" "jenkins" {
  name = "${var.project_name}-jenkins-cert"
  managed {
    domains = ["jenkins.${var.dns_name}"]
  }
}

resource "kubectl_manifest" "jenkins-frontend-config" {
  yaml_body = <<YAML
apiVersion: networking.gke.io/v1beta1
kind: FrontendConfig
metadata:
  name: jenkins-frontend-config
  namespace: default
spec:
  redirectToHttps:
    enabled: true
    responseCodeName: MOVED_PERMANENTLY_DEFAULT
YAML
}

# Jenkins Helm install
resource "helm_release" "jenkins" {
  name       = "jenkins"
  chart      = "jenkins"
  repository = "https://charts.jenkins.io"
  version    = "5.10.13"
  timeout    = 900

  # Wait for node pool to exist before installing Jenkins to avoid a timeout
  depends_on = [google_container_node_pool.primary_nodes]

## Configure Jenkins Config as Code
## https://github.com/jenkinsci/configuration-as-code-plugin
  values = [
    "${file("charts/jenkins/values.yaml")}",
        <<YAML
controller:
  additionalSecrets:
  - name: browserstack_access_key
    value: "${var.browserstack_access_key}"
  - name: google_service_account_key
    value: "${google_service_account_key.jenkins.private_key}"
  - name: oauth_client_secret
    value: "${var.oauth_client_secret}"
  - name: github_app_private_key
    value: "${var.github_app_private_key}"
  - name: jenkins_api_key
    value: "${var.jenkins_api_key}"
  - name: claude_code_oauth_token
    value: "${var.claude_code_oauth_token}"
  - name: aws_ses_access_key_id
    value: "${var.aws_ses_access_key_id}"
  - name: aws_ses_secret_access_key
    value: "${var.aws_ses_secret_access_key}"
  - name: jira_api_key
    value: "${var.jira_api_key}"
  - name: discord_webhook_url
    value: "${var.discord_webhook_url}"
  - name: claude_org_id
    value: "${var.claude_org_id}"
  - name: CLAUDE_ROUTINE_FIRE_URL_CHALK
    value: "${var.CLAUDE_ROUTINE_FIRE_URL_CHALK}"
  - name: CLAUDE_ROUTINE_TOKEN_CHALK
    value: "${var.CLAUDE_ROUTINE_TOKEN_CHALK}"
  - name: CLAUDE_ROUTINE_FIRE_URL_GCP_SETUP
    value: "${var.CLAUDE_ROUTINE_FIRE_URL_GCP_SETUP}"
  - name: CLAUDE_ROUTINE_TOKEN_GCP_SETUP
    value: "${var.CLAUDE_ROUTINE_TOKEN_GCP_SETUP}"
  - name: CLAUDE_ROUTINE_FIRE_URL_MINORDOMO
    value: "${var.CLAUDE_ROUTINE_FIRE_URL_MINORDOMO}"
  - name: CLAUDE_ROUTINE_TOKEN_MINORDOMO
    value: "${var.CLAUDE_ROUTINE_TOKEN_MINORDOMO}"
  - name: CLAUDE_ROUTINE_WORKER_FIRE_URL_MINORDOMO
    value: "${var.CLAUDE_ROUTINE_WORKER_FIRE_URL_MINORDOMO}"
  - name: CLAUDE_ROUTINE_WORKER_TOKEN_MINORDOMO
    value: "${var.CLAUDE_ROUTINE_WORKER_TOKEN_MINORDOMO}"
  - name: CLAUDE_ROUTINE_FIRE_URL_NUMBER_QUEST
    value: "${var.CLAUDE_ROUTINE_FIRE_URL_NUMBER_QUEST}"
  - name: CLAUDE_ROUTINE_TOKEN_NUMBER_QUEST
    value: "${var.CLAUDE_ROUTINE_TOKEN_NUMBER_QUEST}"
  ingress:
    annotations:
      kubernetes.io/ingress.global-static-ip-name: "${var.project_name}-jenkins-ip"
      ingress.gcp.kubernetes.io/pre-shared-cert: "${var.project_name}-jenkins-cert"
      networking.gke.io/v1beta1.FrontendConfig: "jenkins-frontend-config"
    hostname: "jenkins.${var.dns_name}"
  probes:
    startupProbe:
      initialDelaySeconds: 120
      periodSeconds: 20
  resources:
    requests:
      cpu: 500m
      memory: 2048Mi
    limits:
      cpu: 500m
      memory: 2048Mi
  sidecars:
    configAutoReload:
      resources:
        requests:
          cpu: 50m
          memory: 500Mi
        limits:
          cpu: 50m
          memory: 500Mi
  overwritePlugins: true
  installLatestSpecifiedPlugins: true
  JCasC:
    defaultConfig: false
    configScripts:
      jenkins-casc-configs: |
        credentials:
          system:
            domainCredentials:
            - credentials:
              - googleRobotPrivateKey:
                  id: "gke_key"
                  projectId: "gke_key"
                  serviceAccountConfig:
                    json:
                      secretJsonKey: $${google_service_account_key}
              - browserStack:
                  id: "browserstack_key"
                  username: "${var.browserstack_username}"
                  accesskey: $${browserstack_access_key}
              - gitHubApp:
                  appID: "${var.github_app_id}"
                  description: "GitHub app"
                  id: "github-app"
                  privateKey: $${github_app_private_key}
              - string:
                  id: "jenkins-api-key"
                  secret: $${jenkins_api_key}
              - string:
                  id: "claude-code-oauth-token"
                  secret: $${claude_code_oauth_token}
              - string:
                  id: "aws-ses-access-key-id"
                  secret: $${aws_ses_access_key_id}
              - string:
                  id: "aws-ses-secret-access-key"
                  secret: $${aws_ses_secret_access_key}
              - string:
                  id: "discord-webhook-url"
                  secret: $${discord_webhook_url}
              - string:
                  id: "claude-org-id"
                  secret: $${claude_org_id}
              - string:
                  id: "CLAUDE_ROUTINE_FIRE_URL_CHALK"
                  secret: $${CLAUDE_ROUTINE_FIRE_URL_CHALK}
              - string:
                  id: "CLAUDE_ROUTINE_TOKEN_CHALK"
                  secret: $${CLAUDE_ROUTINE_TOKEN_CHALK}
              - string:
                  id: "CLAUDE_ROUTINE_FIRE_URL_GCP_SETUP"
                  secret: $${CLAUDE_ROUTINE_FIRE_URL_GCP_SETUP}
              - string:
                  id: "CLAUDE_ROUTINE_TOKEN_GCP_SETUP"
                  secret: $${CLAUDE_ROUTINE_TOKEN_GCP_SETUP}
              - string:
                  id: "CLAUDE_ROUTINE_FIRE_URL_MINORDOMO"
                  secret: $${CLAUDE_ROUTINE_FIRE_URL_MINORDOMO}
              - string:
                  id: "CLAUDE_ROUTINE_TOKEN_MINORDOMO"
                  secret: $${CLAUDE_ROUTINE_TOKEN_MINORDOMO}
              - string:
                  id: "CLAUDE_ROUTINE_WORKER_FIRE_URL_MINORDOMO"
                  secret: $${CLAUDE_ROUTINE_WORKER_FIRE_URL_MINORDOMO}
              - string:
                  id: "CLAUDE_ROUTINE_WORKER_TOKEN_MINORDOMO"
                  secret: $${CLAUDE_ROUTINE_WORKER_TOKEN_MINORDOMO}

              - string:
                  id: "CLAUDE_ROUTINE_FIRE_URL_NUMBER_QUEST"
                  secret: $${CLAUDE_ROUTINE_FIRE_URL_NUMBER_QUEST}
              - string:
                  id: "CLAUDE_ROUTINE_TOKEN_NUMBER_QUEST"
                  secret: $${CLAUDE_ROUTINE_TOKEN_NUMBER_QUEST}
              - usernamePassword:
                  id: "jira-api-key"
                  username: "${var.jira_api_username}"
                  password: $${jira_api_key}
        jenkins:
          authorizationStrategy:
            globalMatrix:
              entries:
              - user:
                  name: "${var.admin_email}"
                  permissions:
                  - "Overall/Administer"
          clouds:
          - kubernetes:
              containerCap: 4
              containerCapStr: "4"
              credentialsId: "gke_key"
              jenkinsTunnel: "jenkins-agent.default.svc.cluster.local:50000"
              name: "kubernetes"
              namespace: "jenkins-worker"
          globalNodeProperties:
          - envVars:
              env:
              - key: "GCP_PROJECT"
                value: "${var.project_id}"
              - key: "GCP_PROJECT_NAME"
                value: "${var.project_name}"
              - key: "ROOT_DOMAIN"
                value: "${var.dns_name}"
              - key: "JIRA_CLOUD_ID"
                value: "${var.jira_cloud_id}"
          numExecutors: 0
          primaryView:
            list:
              columns:
              - "status"
              - "weather"
              - "jobName"
              - "lastSuccess"
              - "lastFailure"
              - "lastDuration"
              - "buildButton"
              - "favoriteColumn"
              jobNames:
              - "chalk"
              - "chalk/main"
              - "chalk_base"
              - "helm-container-build/main"
              - "majordomo/main"
              - "minordomo-container-builder/main"
              - "minordomo-plan/main"
              - "minordomo-step/main"
              - "minordomo-sweep/main"
              name: "Mainline"
              recurse: true
          securityRealm:
            googleOAuth2:
              clientId: "${var.oauth_client_id}"
              clientSecret: $${oauth_client_secret}
          views:
          - list:
              columns:
              - "status"
              - "weather"
              - "jobName"
              - "lastSuccess"
              - "lastFailure"
              - "lastDuration"
              - "buildButton"
              - "favoriteColumn"
              jobNames:
              - "chalk"
              - "chalk/main"
              - "chalk_base"
              - "helm-container-build/main"
              - "majordomo/main"
              - "minordomo-container-builder/main"
              - "minordomo-plan/main"
              - "minordomo-step/main"
              - "minordomo-sweep/main"
              name: "Mainline"
              recurse: true
          - all:
              name: "all"
        security:
          queueItemAuthenticator:
            authenticators:
            - global:
                strategy:
                  specificUsersAuthorizationStrategy:
                    userid: "${var.admin_email}"
        unclassified:
          defaultFolderConfiguration:
            healthMetrics:
            - "primaryBranchHealthMetric"
          location:
            adminAddress: "${var.admin_email}"
            url: "https://jenkins.${var.dns_name}/"
          throttleJobProperty:
            categories:
            - categoryName: "chalk-ci"
              maxConcurrentTotal: 1
          timestamper:
            allPipelines: true
          globalLibraries:
            libraries:
            - allowVersionOverride: false
              cachingConfiguration:
                includedVersionsStr: "main"
                refreshTimeMinutes: 0
              defaultVersion: "main"
              implicit: true
              name: "minordomo"
              retriever:
                modernSCM:
                  scm:
                    github:
                      configuredByUrl: true
                      credentialsId: "github-app"
                      repoOwner: "wcjordan"
                      repository: "minordomo"
                      repositoryUrl: "https://github.com/wcjordan/minordomo"
                      traits:
                      - headWildcardFilter:
                          includes: "main"
            - cachingConfiguration:
                includedVersionsStr: "main"
                refreshTimeMinutes: 0
              defaultVersion: "main"
              name: "jenkins-shared-library"
              retriever:
                modernSCM:
                  libraryPath: "jenkins-shared-library/"
                  scm:
                    github:
                      configuredByUrl: true
                      credentialsId: "github-app"
                      repoOwner: "wcjordan"
                      repository: "gcp-setup"
                      repositoryUrl: "https://github.com/wcjordan/gcp-setup"
                      traits:
                      - headWildcardFilter:
                          includes: "main"
YAML
  ]
}

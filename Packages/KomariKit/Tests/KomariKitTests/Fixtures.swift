import Foundation

/// 按 Komari 1.6 的真实响应格式整理的样例（节点名、uuid 都是虚构的）。
enum Fixtures {
    static let nodeA = "11111111-2222-4333-8444-555555555555"
    static let nodeB = "66666666-7777-4888-9999-aaaaaaaaaaaa"

    static let version = #"{"data":{"hash":"ae1ae2a2e2df78dfdc262639f6d20734fd9dacbb","version":"1.6.2"},"message":"","status":"success"}"#

    static let publicSettings = #"""
    {"data":{"cors_origin_check_enabled":true,"custom_body":"","custom_head":"","description":"A simple server monitor tool.","disable_password_login":false,"oauth_enable":false,"oauth_provider":"github","ping_record_preserve_time":24,"private_site":false,"record_enabled":true,"record_preserve_time":720,"sitename":"Komari","theme":"Emerald","theme_settings":{"_komari_onboarding_v1":{"seen":["workbench"],"workbenchOpened":true},"dataUpdateInterval":3,"defaultViewMode":"card","pingNetworkOrder":"电信,联通,移动","rpcTransportMode":"websocket"}},"message":"","status":"success"}
    """#

    static let nodes = #"""
    {"jsonrpc":"2.0","id":1,"result":{
      "11111111-2222-4333-8444-555555555555":{"uuid":"11111111-2222-4333-8444-555555555555","name":"Tokyo-ARM","cpu_name":"Neoverse-N1","virtualization":"kvm","arch":"arm64","cpu_cores":4,"cpu_physical_cores":4,"os":"Ubuntu 24.04.5 LTS","kernel_version":"6.8.0-1017","gpu_name":"None","region":"🇯🇵","mem_total":25137184768,"swap_total":0,"disk_total":155929832448,"weight":2,"price":0,"billing_cycle":0,"auto_renewal":false,"currency":"$","expired_at":null,"group":"","tags":"","hidden":false,"traffic_limit":10995116277760,"traffic_limit_type":"up","created_at":"2026-11-20T14:14:20.181528497Z","updated_at":"2026-12-07T17:42:40.767691648Z"},
      "66666666-7777-4888-9999-aaaaaaaaaaaa":{"uuid":"66666666-7777-4888-9999-aaaaaaaaaaaa","name":"Osaka-AMD","cpu_name":"AMD EPYC 7551 32-Core Processor","virtualization":"kvm","arch":"amd64","cpu_cores":2,"cpu_physical_cores":1,"os":"Ubuntu 24.04.5 LTS","kernel_version":"6.8.0-1013","gpu_name":"None","region":"🇯🇵","mem_total":998367232,"swap_total":0,"disk_total":51916660224,"weight":1,"price":5.5,"billing_cycle":30,"auto_renewal":true,"currency":"$","expired_at":"0001-01-01T00:00:00Z","group":"生产","tags":"web;db","hidden":false,"traffic_limit":0,"traffic_limit_type":"max","created_at":"2026-11-20T14:14:20.194164525Z","updated_at":"2026-12-07T17:45:44.215020948+08:00"}
    }}
    """#

    static let latestStatus = #"""
    {"jsonrpc":"2.0","id":1,"result":{
      "11111111-2222-4333-8444-555555555555":{"client":"11111111-2222-4333-8444-555555555555","time":"2026-12-07T17:47:50.144617879Z","cpu":4.0226274,"gpu":0,"ram":6156857344,"ram_total":25137184768,"swap":0,"swap_total":0,"load":0.53,"load5":0.46,"load15":0.39,"temp":0,"disk":66593065472,"disk_total":155929832448,"net_in":3134,"net_out":6321,"net_total_up":483785021,"net_total_down":928601673,"process":397,"connections":116,"connections_udp":17,"online":true,"uptime":44718,"ping":{"1":{"name":"电信","latest":248,"avg":248,"tail":0,"loss":0,"min":248,"max":248},"2":{"name":"联通","latest":313,"avg":313,"tail":0.02564102564102564,"loss":0,"min":309,"max":320}}},
      "66666666-7777-4888-9999-aaaaaaaaaaaa":{"client":"66666666-7777-4888-9999-aaaaaaaaaaaa","time":"2026-12-07T17:47:50.434812449Z","cpu":1.3355592,"gpu":0,"ram":363630592,"ram_total":998367232,"swap":0,"swap_total":0,"load":0.21,"load5":0.11,"load15":0.1,"temp":0,"disk":3940218368,"disk_total":51916660224,"net_in":3199,"net_out":3467,"net_total_up":125061948567,"net_total_down":126393322693,"process":125,"connections":68,"connections_udp":6,"online":false,"uptime":1598603}
    }}
    """#

    static let loadHistory = #"""
    {"data":{"count":3,"has_gpu_data":false,"records":[
      {"client":"11111111-2222-4333-8444-555555555555","time":"2026-12-07T16:49:00Z","cpu":6.5,"gpu":0,"ram":6000000000,"ram_total":0,"swap":0,"swap_total":0,"load":0.7,"temp":0,"disk":66449594112,"disk_total":0,"net_in":4000,"net_out":4100,"net_total_up":463057138,"net_total_down":891179066,"traffic_up":244089,"traffic_down":229057,"process":395,"connections":73,"connections_udp":17},
      {"client":"11111111-2222-4333-8444-555555555555","time":"2026-12-07T16:47:00Z","cpu":5.071302,"gpu":0,"ram":5968085504,"ram_total":0,"swap":0,"swap_total":0,"load":0.604375,"temp":0,"disk":66449594112,"disk_total":0,"net_in":3852,"net_out":4045,"net_total_up":463057138,"net_total_down":891179066,"traffic_up":244089,"traffic_down":229057,"process":395,"connections":73,"connections_udp":17},
      {"client":"11111111-2222-4333-8444-555555555555","time":"2026-12-07T16:48:00Z","cpu":5.2,"gpu":0,"ram":5970000000,"ram_total":0,"swap":0,"swap_total":0,"load":0.61,"temp":0,"disk":66449594112,"disk_total":0,"net_in":3900,"net_out":4000,"net_total_up":463057138,"net_total_down":891179066,"traffic_up":244089,"traffic_down":229057,"process":395,"connections":74,"connections_udp":17}
    ]},"message":"","status":"success"}
    """#

    static let pingHistory = #"""
    {"data":{"count":4,"basic_info":[{"client":"11111111-2222-4333-8444-555555555555","loss":0,"min":94,"max":320}],
      "records":[
        {"task_id":2,"time":"2026-12-07T17:46:00Z","value":313,"client":"11111111-2222-4333-8444-555555555555"},
        {"task_id":1,"time":"2026-12-07T17:46:00Z","value":248,"client":"11111111-2222-4333-8444-555555555555"},
        {"task_id":1,"time":"2026-12-07T17:45:00Z","value":-1,"client":"11111111-2222-4333-8444-555555555555"},
        {"task_id":1,"time":"2026-12-07T17:44:00Z","value":250,"client":"11111111-2222-4333-8444-555555555555"}
      ],
      "tasks":[
        {"avg":313,"default_on":true,"id":2,"interval":30,"loss":0,"max":320,"min":309,"name":"联通","total":60,"type":"icmp"},
        {"avg":248,"default_on":true,"id":1,"interval":30,"loss":0.35,"max":255,"min":247,"name":"电信","total":60,"type":"icmp"}
      ]},"message":"","status":"success"}
    """#

    static let emptyLoad = #"{"data":{"count":0,"has_gpu_data":false,"records":[]},"message":"","status":"success"}"#
    static let guestMe = #"{"jsonrpc":"2.0","id":1,"result":{"2fa_enabled":false,"logged_in":false,"sso_id":"","sso_type":"","username":"","uuid":""}}"#
    static let rpcMethodNotFound = #"{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"method not found","data":"common:nope"}}"#
    static let loginSuccess = #"{"data":{"set-cookie":{"session_token":"abc123"}},"message":"","status":"success"}"#
    static let loginNeeds2FA = #"{"status":"error","message":"2FA code is required","data":null}"#
    static let loginBadPassword = #"{"status":"error","message":"Invalid credentials","data":null}"#
    static let html = "<!doctype html><html><head><title>Some site</title></head><body></body></html>"
}

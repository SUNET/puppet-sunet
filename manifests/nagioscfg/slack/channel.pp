define sunet::nagioscfg::slack::channel() {
  sunet::nagioscfg::command {"notify-service-to-slack-${name}":
    command_line => "/usr/lib/nagios/plugins/slack_nagios.pl -field slack_channel=#${name} -field HOSTALIAS='\$HOSTNAME\$' -field SERVICEDESC='\$SERVICEDESC\$' -field SERVICESTATE='\$SERVICESTATE\$' -field SERVICEOUTPUT='\$SERVICEOUTPUT\$' -field NOTIFICATIONTYPE='\$NOTIFICATIONTYPE\$'"
  }
  sunet::nagioscfg::command {"notify-host-to-slack-${name}":
    command_line => "/usr/lib/nagios/plugins/slack_nagios.pl -field slack_channel=#${name} -field HOSTALIAS='\$HOSTNAME\$' -field HOSTSTATE='\$HOSTSTATE\$' -field HOSTOUTPUT='\$HOSTOUTPUT\$' -field NOTIFICATIONTYPE='\$NOTIFICATIONTYPE\$'"
  }
}

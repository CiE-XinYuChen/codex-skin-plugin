#import <Cocoa/Cocoa.h>
#import <sys/stat.h>

static NSString *const ChatGPTBundleIdentifier = @"com.openai.codex";

static void ConfigureApplicationIcon(void) {
  if (@available(macOS 11.0, *)) {
    NSImage *icon = [NSImage imageWithSystemSymbolName:@"paintpalette.fill"
                              accessibilityDescription:@"Codex Skin Plugin"];
    if (icon != nil) {
      NSImageSymbolConfiguration *configuration =
          [NSImageSymbolConfiguration configurationWithPointSize:96
                                                          weight:NSFontWeightSemibold];
      icon = [icon imageWithSymbolConfiguration:configuration];
      [icon setSize:NSMakeSize(128, 128)];
      NSApp.applicationIconImage = icon;
    }
  }
}

static NSView *SecuritySummaryView(void) {
  NSArray<NSString *> *items = @[
    @"✓ 安装 Codex Plugin 与本机主题引擎 / Install the plugin and local theme engine",
    @"✓ 只写入当前用户目录；不修改 ChatGPT.app、app.asar 或签名",
    @"✓ 仅使用回环 CDP；保持 Gatekeeper 开启并验证发布清单"
  ];
  NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 490, 96)];
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeLeading;
  stack.spacing = 7;
  for (NSString *item in items) {
    NSTextField *label = [NSTextField labelWithString:item];
    label.textColor = NSColor.secondaryLabelColor;
    label.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    label.maximumNumberOfLines = 2;
    [stack addArrangedSubview:label];
  }
  return stack;
}

static void ShowError(NSString *title, NSString *details) {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.alertStyle = NSAlertStyleCritical;
  alert.messageText = title;
  alert.informativeText = details.length > 0 ? details : @"Unknown installer error.";
  [alert addButtonWithTitle:@"关闭 / Close"];
  [alert runModal];
}

static NSString *TrimmedDiagnostic(NSString *value) {
  NSString *trimmed = [value stringByTrimmingCharactersInSet:
      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (trimmed.length <= 2400) {
    return trimmed;
  }
  return [@"…\n" stringByAppendingString:
      [trimmed substringFromIndex:trimmed.length - 2398]];
}

static NSString *ValueForOutputKey(NSString *output, NSString *key) {
  NSString *prefix = [key stringByAppendingString:@"="];
  for (NSString *line in [output componentsSeparatedByCharactersInSet:
      [NSCharacterSet newlineCharacterSet]]) {
    if ([line hasPrefix:prefix]) {
      return [line substringFromIndex:prefix.length];
    }
  }
  return nil;
}

static NSURL *ChatGPTApplicationURL(void) {
  NSURL *registered = [[NSWorkspace sharedWorkspace]
      URLForApplicationWithBundleIdentifier:ChatGPTBundleIdentifier];
  if (registered != nil) {
    return registered;
  }
  NSArray<NSString *> *fallbacks = @[
    @"/Applications/ChatGPT.app",
    [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/ChatGPT.app"]
  ];
  for (NSString *path in fallbacks) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
      return [NSURL fileURLWithPath:path isDirectory:YES];
    }
  }
  return nil;
}

static int RunInstaller(NSString **standardOutput, NSString **standardError) {
  NSBundle *bundle = NSBundle.mainBundle;
  NSString *resources = bundle.resourcePath;
  NSString *script = [resources stringByAppendingPathComponent:@"install-plugin-macos.sh"];
  NSString *marketplace = [resources stringByAppendingPathComponent:@"marketplace"];
  NSFileManager *manager = NSFileManager.defaultManager;
  BOOL isDirectory = NO;
  if (![manager fileExistsAtPath:script] ||
      ![manager fileExistsAtPath:marketplace isDirectory:&isDirectory] || !isDirectory) {
    *standardError = @"The signed installer resources are incomplete.";
    return 70;
  }

  NSURL *chatGPTURL = ChatGPTApplicationURL();
  if (chatGPTURL == nil) {
    *standardError = @"未找到 ChatGPT.app。请先从官方渠道安装并启动一次 ChatGPT，然后重试。\n\nChatGPT.app was not found. Install and launch the official app once, then retry.";
    return 69;
  }
  NSString *codexBinary = [[chatGPTURL path]
      stringByAppendingPathComponent:@"Contents/Resources/codex"];
  if (![manager isExecutableFileAtPath:codexBinary]) {
    *standardError = @"ChatGPT.app does not contain the Codex plugin CLI required by this installer.";
    return 69;
  }

  NSString *temporaryDirectory = [NSTemporaryDirectory()
      stringByAppendingPathComponent:[NSString stringWithFormat:@"codex-skin-installer-ui.%@",
                                      NSUUID.UUID.UUIDString]];
  NSError *directoryError = nil;
  if (![manager createDirectoryAtPath:temporaryDirectory
           withIntermediateDirectories:NO
                            attributes:@{NSFilePosixPermissions: @0700}
                                 error:&directoryError]) {
    *standardError = directoryError.localizedDescription;
    return 73;
  }
  NSString *stdoutPath = [temporaryDirectory stringByAppendingPathComponent:@"stdout.txt"];
  NSString *stderrPath = [temporaryDirectory stringByAppendingPathComponent:@"stderr.txt"];
  [manager createFileAtPath:stdoutPath contents:nil attributes:@{NSFilePosixPermissions: @0600}];
  [manager createFileAtPath:stderrPath contents:nil attributes:@{NSFilePosixPermissions: @0600}];
  NSFileHandle *stdoutHandle = [NSFileHandle fileHandleForWritingAtPath:stdoutPath];
  NSFileHandle *stderrHandle = [NSFileHandle fileHandleForWritingAtPath:stderrPath];

  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  task.arguments = @[script, @"--source", marketplace];
  NSMutableDictionary<NSString *, NSString *> *environment =
      [NSProcessInfo.processInfo.environment mutableCopy];
  NSString *installHome = NSHomeDirectory();
  BOOL noninteractive = [environment[@"CODEX_SKIN_INSTALLER_NONINTERACTIVE"] boolValue];
  NSString *testHome = environment[@"CODEX_SKIN_INSTALLER_TEST_HOME"];
  if (noninteractive && testHome.length > 0 && [testHome hasPrefix:@"/"]) {
    installHome = [testHome stringByStandardizingPath];
  }
  environment[@"HOME"] = installHome;
  environment[@"CODEX_HOME"] = [installHome stringByAppendingPathComponent:@".codex"];
  environment[@"CODEX_SKIN_CHATGPT_APP"] = chatGPTURL.path;
  environment[@"CODEX_SKIN_CODEX_BIN"] = codexBinary;
  task.environment = environment;
  task.standardOutput = stdoutHandle;
  task.standardError = stderrHandle;

  NSError *launchError = nil;
  BOOL launched = [task launchAndReturnError:&launchError];
  if (launched) {
    [task waitUntilExit];
  }
  [stdoutHandle closeFile];
  [stderrHandle closeFile];
  NSData *stdoutData = [NSData dataWithContentsOfFile:stdoutPath] ?: NSData.data;
  NSData *stderrData = [NSData dataWithContentsOfFile:stderrPath] ?: NSData.data;
  *standardOutput = [[NSString alloc] initWithData:stdoutData encoding:NSUTF8StringEncoding] ?: @"";
  *standardError = [[NSString alloc] initWithData:stderrData encoding:NSUTF8StringEncoding] ?: @"";
  [manager removeItemAtPath:temporaryDirectory error:nil];

  if (!launched) {
    *standardError = launchError.localizedDescription ?: @"Could not launch the installer helper.";
    return 70;
  }
  return task.terminationStatus;
}

static int RunThemeEngine(NSString *engineRoot,
                          NSString *startScript,
                          BOOL restartExisting,
                          NSString **standardOutput,
                          NSString **standardError) {
  NSFileManager *manager = NSFileManager.defaultManager;
  NSString *expectedRoot = [[NSHomeDirectory()
      stringByAppendingPathComponent:@".codex/codex-skin-plugin"] stringByStandardizingPath];
  NSString *expectedScript = [expectedRoot
      stringByAppendingPathComponent:@"scripts/start-codex-skin-plugin-macos.sh"];
  NSDictionary<NSFileAttributeKey, id> *rootAttributes =
      [manager attributesOfItemAtPath:expectedRoot error:nil];
  NSDictionary<NSFileAttributeKey, id> *scriptAttributes =
      [manager attributesOfItemAtPath:expectedScript error:nil];
  if (![engineRoot isEqualToString:expectedRoot] ||
      ![startScript isEqualToString:expectedScript] ||
      ![[expectedRoot stringByResolvingSymlinksInPath] isEqualToString:expectedRoot] ||
      ![rootAttributes[NSFileType] isEqualToString:NSFileTypeDirectory] ||
      [rootAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
      ![scriptAttributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
      [scriptAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
      ![manager isExecutableFileAtPath:expectedScript]) {
    *standardError = @"The verified theme engine launcher is missing or resolved outside ~/.codex/codex-skin-plugin.";
    return 70;
  }

  NSURL *chatGPTURL = ChatGPTApplicationURL();
  if (chatGPTURL == nil) {
    *standardError = @"ChatGPT.app was not found after installation.";
    return 69;
  }

  NSString *temporaryDirectory = [NSTemporaryDirectory()
      stringByAppendingPathComponent:[NSString stringWithFormat:@"codex-skin-engine-ui.%@",
                                      NSUUID.UUID.UUIDString]];
  NSError *directoryError = nil;
  if (![manager createDirectoryAtPath:temporaryDirectory
           withIntermediateDirectories:NO
                            attributes:@{NSFilePosixPermissions: @0700}
                                 error:&directoryError]) {
    *standardError = directoryError.localizedDescription;
    return 73;
  }
  NSString *stdoutPath = [temporaryDirectory stringByAppendingPathComponent:@"stdout.txt"];
  NSString *stderrPath = [temporaryDirectory stringByAppendingPathComponent:@"stderr.txt"];
  [manager createFileAtPath:stdoutPath contents:nil attributes:@{NSFilePosixPermissions: @0600}];
  [manager createFileAtPath:stderrPath contents:nil attributes:@{NSFilePosixPermissions: @0600}];
  NSFileHandle *stdoutHandle = [NSFileHandle fileHandleForWritingAtPath:stdoutPath];
  NSFileHandle *stderrHandle = [NSFileHandle fileHandleForWritingAtPath:stderrPath];

  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
  task.arguments = restartExisting ? @[expectedScript, @"--restart-existing"] : @[expectedScript];
  NSMutableDictionary<NSString *, NSString *> *environment =
      [NSProcessInfo.processInfo.environment mutableCopy];
  environment[@"HOME"] = NSHomeDirectory();
  environment[@"CODEX_HOME"] = [NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
  environment[@"CODEX_APP_BUNDLE"] = chatGPTURL.path;
  task.environment = environment;
  task.standardOutput = stdoutHandle;
  task.standardError = stderrHandle;

  NSError *launchError = nil;
  BOOL launched = [task launchAndReturnError:&launchError];
  if (launched) {
    [task waitUntilExit];
  }
  [stdoutHandle closeFile];
  [stderrHandle closeFile];
  NSData *stdoutData = [NSData dataWithContentsOfFile:stdoutPath] ?: NSData.data;
  NSData *stderrData = [NSData dataWithContentsOfFile:stderrPath] ?: NSData.data;
  *standardOutput = [[NSString alloc] initWithData:stdoutData encoding:NSUTF8StringEncoding] ?: @"";
  *standardError = [[NSString alloc] initWithData:stderrData encoding:NSUTF8StringEncoding] ?: @"";
  [manager removeItemAtPath:temporaryDirectory error:nil];

  if (!launched) {
    *standardError = launchError.localizedDescription ?: @"Could not launch the theme engine.";
    return 70;
  }
  return task.terminationStatus;
}

int main(void) {
  @autoreleasepool {
    umask(077);
    BOOL noninteractive = [NSProcessInfo.processInfo.environment
        [@"CODEX_SKIN_INSTALLER_NONINTERACTIVE"] boolValue];
    if (noninteractive) {
      NSString *standardOutput = @"";
      NSString *standardError = @"";
      int status = RunInstaller(&standardOutput, &standardError);
      if (standardOutput.length > 0) {
        fprintf(stdout, "%s", standardOutput.UTF8String);
      }
      if (standardError.length > 0) {
        fprintf(stderr, "%s", standardError.UTF8String);
      }
      return status;
    }

    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    ConfigureApplicationIcon();
    [NSApp activateIgnoringOtherApps:YES];

    NSAlert *welcome = [[NSAlert alloc] init];
    welcome.alertStyle = NSAlertStyleInformational;
    welcome.icon = NSApp.applicationIconImage;
    welcome.messageText = @"安装 Codex Skin Plugin";
    welcome.informativeText =
        @"安装器会验证签名包，安装并启用可对话的主题 Skill、MCP 工具与本机主题引擎。最后一步可由此独立安装器安全启动主题；不会修改官方应用。\n\nInstall the conversational plugin and local theme engine for the current user.";
    welcome.accessoryView = SecuritySummaryView();
    [welcome addButtonWithTitle:@"安装 / Install"];
    [welcome addButtonWithTitle:@"取消 / Cancel"];
    if ([welcome runModal] != NSAlertFirstButtonReturn) {
      return 0;
    }

    NSString *standardOutput = @"";
    NSString *standardError = @"";
    int status = RunInstaller(&standardOutput, &standardError);
    if (status != 0) {
      NSString *diagnostic = TrimmedDiagnostic(standardError.length > 0
                                                   ? standardError
                                                   : standardOutput);
      ShowError(@"安装未完成 / Installation failed", diagnostic);
      return status;
    }

    NSString *version = ValueForOutputKey(standardOutput, @"PLUGIN_VERSION") ?: @"";
    NSString *engineRoot = ValueForOutputKey(standardOutput, @"ENGINE_ROOT");
    NSString *startScript = ValueForOutputKey(standardOutput, @"START_SCRIPT");
    NSString *deepLink = ValueForOutputKey(standardOutput, @"DEEP_LINK");
    NSString *expectedEngineRoot = [[NSHomeDirectory()
        stringByAppendingPathComponent:@".codex/codex-skin-plugin"] stringByStandardizingPath];
    NSString *expectedStartScript = [expectedEngineRoot
        stringByAppendingPathComponent:@"scripts/start-codex-skin-plugin-macos.sh"];
    if (deepLink == nil || ![deepLink hasPrefix:@"codex://plugins/install/"] ||
        ![engineRoot isEqualToString:expectedEngineRoot] ||
        ![startScript isEqualToString:expectedStartScript]) {
      ShowError(@"安装验证失败", @"Codex installed the plugin, but the verified engine or plugin deep link was missing.");
      return 70;
    }

    BOOL chatGPTRunning =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:ChatGPTBundleIdentifier].count > 0;
    NSAlert *success = [[NSAlert alloc] init];
    success.alertStyle = NSAlertStyleInformational;
    success.icon = NSApp.applicationIconImage;
    success.messageText = @"Codex Skin Plugin 与主题引擎已安装";
    success.informativeText = [NSString stringWithFormat:
        @"版本 %@ 已安装并启用。点击继续后，安装器会%@ ChatGPT，以回环 CDP 启动主题引擎，再打开 Codex 插件页。随后新建任务并说：\n\n“使用 codex-skin-plugin 按你喜欢的风格设计浅色和深色主题；没有提供图片时，请主动使用 ImageGen 创作背景。先预览，不要立即应用。”\n\n选择“稍后”不会启用实时主题。之后可直接在设计器卡片点击应用；若需要重启，卡片会原位显示独立确认，无需在聊天框输入确认。桌面的 Codex Skin Plugin.command 仅作为回退入口。",
        version,
        chatGPTRunning ? @"受控重启" : @"启动"];
    [success addButtonWithTitle:chatGPTRunning ? @"重启、应用主题并打开 Codex"
                                                    : @"应用主题并打开 Codex"];
    [success addButtonWithTitle:@"稍后 / Later"];
    if ([success runModal] == NSAlertFirstButtonReturn) {
      NSString *engineOutput = @"";
      NSString *engineError = @"";
      int engineStatus = RunThemeEngine(engineRoot, startScript, chatGPTRunning,
                                        &engineOutput, &engineError);
      if (engineStatus != 0) {
        NSString *diagnostic = TrimmedDiagnostic(engineError.length > 0
                                                     ? engineError
                                                     : engineOutput);
        ShowError(@"插件已安装，但主题未启动 / Theme start failed", diagnostic);
        return engineStatus;
      }
      NSURL *url = [NSURL URLWithString:deepLink];
      if (url == nil || ![[NSWorkspace sharedWorkspace] openURL:url]) {
        ShowError(@"无法打开 Codex", @"主题已启动且插件已安装。请在 ChatGPT.app 的 Plugins 中手动选择 Codex Skin Plugin。" );
        return 74;
      }
    }
    return 0;
  }
}

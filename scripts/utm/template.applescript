-- Keep user-supplied paths and names out of the AppleScript source.
on run argv
    set {phase, vmName, finalName, mediaPath, bridgeName} to argv
    tell application "UTM"
        if finalName is in (get name of every virtual machine) then error "Template already exists: " & finalName
        if phase is "import" then
            set diskFile to (POSIX file mediaPath) as alias
            set cfg to {name:finalName, os:linux, memory:8192, ¬
                drives:{{removable:false, source:diskFile}}, ¬
                network interfaces:{{mode:shared}, {mode:bridged, host interface:bridgeName}}}
            set builder to make new virtual machine with properties {backend:apple, configuration:cfg}
            return id of builder
        end if
        if phase is "create" then
            if vmName is in (get name of every virtual machine) then error "Builder already exists"
            set cfg to {name:vmName, os:linux, memory:8192, ¬
                drives:{{guest size:40960}}, network interfaces:{{mode:shared}}, ¬
                displays:{{dynamic resolution:false}}}
            set builder to make new virtual machine with properties {backend:apple, configuration:cfg}
            return id of builder
        end if

        set builder to get virtual machine id vmName
        if (status of builder) is not stopped then error "Builder must be stopped"
        if phase is "attach" then
            -- UTM's Linux creation API disables keyboard input and exposes no
            -- keyboard setting. Modify only this new, stopped builder.
            set plistPath to (POSIX path of (get file of builder)) & "/config.plist"
            do shell script "/usr/bin/plutil -replace Virtualization.Keyboard -string Generic " & quoted form of plistPath
            reload configuration builder
            set isoFile to (POSIX file mediaPath) as alias
            set diskID to id of item 1 of drives of (get configuration of builder)
            update configuration builder with {drives:{{id:diskID}, {removable:true, source:isoFile}}}
            set diskList to drives of (get configuration of builder)
            if (count diskList) is not 2 or not (removable of item 2 of diskList) then error "Installer attachment failed"
        else if phase is "finish" then
            set diskList to drives of (get configuration of builder)
            if (count diskList) is not 2 then error "Unexpected builder drives"
            if removable of item 1 of diskList then error "Expected a fixed system disk"
            if not (removable of item 2 of diskList) then error "Expected a removable installer"
            set diskID to id of item 1 of diskList
            -- UTM removes omitted drives. Retain the installed disk by ID.
            set adapters to {{mode:shared}, {mode:bridged, host interface:bridgeName}}
            update configuration builder with {drives:{{id:diskID}}, displays:{}, network interfaces:adapters}
            set cfg to get configuration of builder
            set adapters to network interfaces of cfg
            set diskList to drives of cfg
            if (count diskList) is not 1 or (id of item 1 of diskList) is not diskID then error "Unexpected template disk"
            if (count adapters) is not 2 then error "Expected two network adapters"
            if (mode of item 1 of adapters) is not shared then error "Missing shared adapter"
            if (mode of item 2 of adapters) is not bridged then error "Missing bridged adapter"
            if (host interface of item 2 of adapters) is not bridgeName then error "Unexpected bridge interface"
            update configuration builder with {name:finalName}
            if (name of builder) is not finalName then error "Template rename failed"
        else
            error "Unknown build phase"
        end if
    end tell
end run

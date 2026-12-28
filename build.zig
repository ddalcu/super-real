// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
const std = @import("std");

pub fn build(b: *std.Build) void {
    // zig build: a folder ready to serve in zig-out/web. It is staged in the cache, and web/publish.sh replaces the site in one step.
    const wasm = b.addExecutable(.{ .name = "avatar", .root_module = core(b, .{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
    }) });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    const site = b.addWriteFiles();
    _ = site.addCopyFile(wasm.getEmittedBin(), "avatar.wasm");
    _ = site.addCopyDirectory(b.path("web"), "", .{ // web/mote needs the last five
        .include_extensions = &.{ ".html", ".js", ".avif", ".bin", ".wasm", ".wgsl", "LICENSE", "LICENSE-APACHE-2.0", "NOTICE" },
    });
    _ = site.addCopyDirectory(b.path("shaders"), "shaders", .{ .include_extensions = &.{".wgsl"} });
    const publish = b.addSystemCommand(&.{ "/bin/sh", "web/publish.sh" });
    publish.addDirectoryArg(site.getDirectory());
    publish.addDirectoryArg(b.graph.path(.install_prefix, "web"));
    publish.has_side_effects = true;
    b.getInstallStep().dependOn(&publish.step);

    // zig build test: every file in core/ is its own test root.
    const test_step = b.step("test", "Test every file in core/");
    for (list(b, "core", ".zig")) |name| {
        const tests = b.addTest(.{ .name = name, .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("core/{s}", .{name})),
            .target = b.graph.host,
        }) });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }
}

fn core(b: *std.Build, target: std.Target.Query) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/main.zig"),
        .target = b.resolveTargetQuery(target),
        .optimize = .fast,
        .strip = true,
    });
}

/// Names of the files in a folder. The build is configured again when that list changes.
fn list(b: *std.Build, folder: []const u8, extension: []const u8) []const []const u8 {
    const io = b.graph.io;
    b.dependOnDirectoryContents(b.path(folder));
    var dir = b.root.openDir(io, folder, .{ .iterate = true }) catch |err| std.process.fatal("{s}: {t}", .{ folder, err });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var files = dir.iterate();
    while (files.next(io) catch |err| std.process.fatal("{s}: {t}", .{ folder, err })) |file| {
        if (file.name[0] != '.' and std.mem.endsWith(u8, file.name, extension)) names.append(b.allocator, b.dupe(file.name)) catch @panic("OOM");
    }
    return names.items;
}

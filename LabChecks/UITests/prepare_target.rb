# Run in an isolated simulator checkout after EngineLab/project.py.
# Requires the xcodeproj gem. The production project generator omits this target.
require 'xcodeproj'
require 'pathname'

root = File.expand_path('../..', __dir__)
project = Xcodeproj::Project.open(File.join(root, 'FadedEngine.xcodeproj'))
app = project.targets.find { |target| target.name == 'FadedEngine' } or abort 'Missing app target'
name = 'FadedAppearanceTests'
abort 'Test target already exists' if project.targets.any? { |target| target.name == name }
suite = project.new_target(:ui_test_bundle, name, :ios, '18.0')
suite.add_dependency(app)
source = project.main_group.new_file('LabChecks/UITests/HomeAppearanceTests.swift')
suite.source_build_phase.add_file_reference(source)
suite.build_configurations.each do |config|
  config.build_settings.merge!('TEST_TARGET_NAME' => app.name,
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.fadedai.tests.appearance', 'SWIFT_VERSION' => '5.0',
    'GENERATE_INFOPLIST_FILE' => 'YES')
end
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(suite)
scheme.set_launch_target(app)
project.save
scheme.save_as(project.path, name, true)

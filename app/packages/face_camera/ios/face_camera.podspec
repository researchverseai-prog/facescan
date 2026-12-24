#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint face_camera.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'face_camera'
  s.version          = '0.1.0'
  s.summary          = 'Front camera that reports the skin colour of the forehead and cheeks for every frame.'
  s.description      = <<-DESC
Front camera that reports the skin colour of the forehead and cheeks for every frame.
                       DESC
  s.homepage         = 'https://github.com/researchverseai-prog/facescan'
  s.license          = { :type => 'Proprietary', :text => 'Internal package' }
  s.author           = 'researchverseai-prog'
  s.source           = { :path => '.' }
  s.source_files = 'face_camera/Sources/face_camera/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  s.resource_bundles = {'face_camera_privacy' => ['face_camera/Sources/face_camera/PrivacyInfo.xcprivacy']}
end

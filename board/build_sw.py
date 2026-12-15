"""Build the ZC702 A9 smoke application after board/build_hw.tcl all."""
import os
import shutil
import vitis

root = os.path.dirname(os.path.abspath(__file__))
workspace = os.path.join(root, "vitis")
if os.path.isdir(workspace):
    shutil.rmtree(workspace)
client = vitis.create_client()
client.set_workspace(workspace)
platform = client.create_platform_component(
    name="arm_platform", hw_design=os.path.join(root, "lilgpu_lane.xsa"),
    os="standalone", cpu="ps7_cortexa9_0", domain_name="standalone_ps7_cortexa9_0")
platform.build()
xpfm = client.find_platform_in_repos("arm_platform")
app = client.create_app_component(
    name="lilgpu_smoke", platform=xpfm, domain="standalone_ps7_cortexa9_0")
app.import_files(from_loc=os.path.join(root, "sw"), files=["main.c", "t01_image.h", "t07_image.h", "t09_image.h"])
app.set_app_config(key="USER_COMPILE_OPTIMIZATION_LEVEL", values=["-O2"])
app.build()
vitis.dispose()

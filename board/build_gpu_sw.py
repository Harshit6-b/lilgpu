"""Build the multi-lane A9 smoke app from the matching GPU XSA."""
import os
import vitis

root = os.path.dirname(os.path.abspath(__file__))
xsa = os.environ.get("LILGPU_XSA", os.path.join(root, "lilgpu_gpu.xsa"))
workspace = os.environ.get("LILGPU_VITIS_WORKSPACE",
                           os.path.join(root, "gpu_dma_vitis"))
client = vitis.create_client()
client.set_workspace(workspace)
platform = client.create_platform_component(
    name="gpu_platform", hw_design=xsa,
    os="standalone", cpu="ps7_cortexa9_0",
    domain_name="standalone_ps7_cortexa9_0")
platform.build()
xpfm = client.find_platform_in_repos("gpu_platform")
app = client.create_app_component(
    name="gpu_smoke", platform=xpfm, domain="standalone_ps7_cortexa9_0")
source = os.environ.get("LILGPU_APP_SOURCE", "gpu_main.c")
app.import_files(from_loc=os.path.join(root, "sw"), files=[source])
app.set_app_config(key="USER_COMPILE_OPTIMIZATION_LEVEL", values=["-O2"])
app.build()
vitis.dispose()

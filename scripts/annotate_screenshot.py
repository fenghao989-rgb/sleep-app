from PIL import Image, ImageDraw
import numpy as np
import sys

img_path = 'screenshots/huanzai_screenshot.png'
out_path = 'screenshots/huanzai_annotated.png'

img = Image.open(img_path).convert('RGB')
arr = np.array(img)
H,W,_ = arr.shape
r=arr[:,:,0]; g=arr[:,:,1]; b=arr[:,:,2]
# detect red button band
mask = (r>150) & (g<120) & (b<120)
rows = np.where(mask.any(axis=1))[0]
if len(rows)==0:
    print('No red band found; abort')
    sys.exit(1)
min_row = int(rows.min())
max_row = int(rows.max())
# find bottom of above content by scanning up from min_row-1
gray = (0.299*r + 0.587*g + 0.114*b).astype(np.uint8)
ref_row = 0
for row in range(min_row-1, -1, -1):
    cnt = np.sum(gray[row]>20)
    if cnt > W*0.02:
        ref_row = row
        break
# gap calculations
gap_above = max(0, min_row - ref_row)
gap_below = max(0, H - (max_row+1))

# draw annotations
draw = ImageDraw.Draw(img)
# button box
draw.rectangle([(0,min_row),(W-1,max_row)], outline='yellow', width=4)
# line for above ref
draw.line([(10,ref_row),(W-10,ref_row)], fill='cyan', width=2)
# arrows and distance texts
mid_x = W//2
# arrow for gap_above
draw.line([(mid_x, ref_row),(mid_x, min_row)], fill='lime', width=3)
draw.text((mid_x+8, (ref_row+min_row)//2), f'gap_above: {gap_above}px', fill='white')
# arrow for gap_below
draw.line([(mid_x, max_row+1),(mid_x, H-1)], fill='red', width=3)
draw.text((mid_x+8, (max_row+1+H-1)//2), f'gap_below: {gap_below}px', fill='white')
# save
img.save(out_path)
print('Annotated saved to', out_path)

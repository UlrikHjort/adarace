--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
--  The menu: the choices of circuit, car and how to race, the car's setup
--  beside them, and all of it remembered in ~/.adaracerc.  What the choices
--  lead to is for App.

with Gtk.Box;
with Gtk.Button;
with Gtk.Combo_Box_Text;
with Gtk.GEntry;
with Gtk.Label;
with Gtk.Scale;

with Renderer;
with School;
with Track;
with Vehicle;

package Main_Menu is

   Menu      : Gtk.Box.Gtk_Box;
   Setup_Box : Gtk.Box.Gtk_Box;     --  the car's setup, on the right
   Status    : Gtk.Label.Gtk_Label; --  a line under the start button

   Combo_Track, Combo_Section, Combo_Car, Combo_Mode, Combo_Opp, Combo_Laps, Combo_Gear,
   Combo_Abs, Combo_Tc, Combo_Time, Combo_Skill,
   Combo_Wear, Combo_Damage, Combo_Lesson, Combo_Aid, Combo_Weather, Combo_Season :
     Gtk.Combo_Box_Text.Gtk_Combo_Box_Text;
   FFB_Scale, Fov_Scale : Gtk.Scale.Gtk_Scale;
   Start_Button : Gtk.Button.Gtk_Button;
   Host_Entry : Gtk.GEntry.Gtk_Entry;

   --  Kept with the choices, though changed while driving
   Options  : Renderer.View_Options;
   Voice_On : Boolean := True;

   type Action is access procedure;
   type Actions is record
      Drive, Changed, Records, Controls : Action;
   end record;

   procedure Build (Do_It : Actions);
   --  Changed: a choice that shows behind the menu

   procedure Setup_Follows_Car;
   --  Once the choices are loaded: the setup shown is the chosen car's

   --  The d-pad: another row, another choice in it
   procedure Move_Row (By : Integer);
   procedure Change_Row (By : Integer);

   procedure Save_Choices;
   procedure Load_Choices;

   procedure List_Sections;
   --  Of the circuit behind the menu, to choose one to practise

   function Chosen_Track return Track.Track_Id;
   function Chosen_Car return Vehicle.Car_Kind;
   function Chosen_Setup return Vehicle.Setup;
   function Lesson_Chosen return School.Lesson_Id;
   procedure Store_Knobs;
   --  The sliders' values, for the car they show

   --  The mode chosen
   function In_School return Boolean;
   function In_Rally return Boolean;
   function In_Career return Boolean;
   function In_Season return Boolean;      --  a career's too
   function Two_Players return Boolean;
   function Hosting return Boolean;
   function Joining_Mode return Boolean;

   Css : constant String :=
     "#menu { background: rgba(10,12,16,0.86); border-radius: 12px; padding: 16px 26px; "
     & "         color: #e8e8ea; min-width: 430px; }"
     & "#title { font-size: 40px; font-weight: 800; color: #ffffff; letter-spacing: 2px; }"
     & "#sub { font-size: 14px; color: #ff5a3c; font-weight: 700; letter-spacing: 3px; }"
     & "#hint { font-size: 12px; color: #9a9ca3; }"
     & "#wheel { font-size: 12px; color: #66dd88; }"
     & "#start { background: #d8322a; background-image: none; color: white; font-size: 18px; "
     & "         font-weight: 800; padding: 12px; border: none; }"
     & "#start:hover, #start:focus { background: #f04338; background-image: none; }"
     & "#pause { background: rgba(10,12,16,0.88); border-radius: 12px; padding: 30px; color: white; }"
     & "#pause label { color: white; font-size: 16px; }"
     & "#pausetitle { font-size: 34px; font-weight: 800; }"
     & "#menu label { color: #d8d8dc; }"
     & "#menu button label { color: #202024; }"
     & "#menu #start label { color: white; }";
   --  The window's style

end Main_Menu;
